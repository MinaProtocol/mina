(* archive.ml -- what the monitor reads from an archive database, along the
   best chain: the canonical blocks and the pending ones that lead to the
   highest block. *)

open Core
open Async
open Signature_lib
open Mina_base
module Field = Snark_params.Tick.Field

type tip = { height : int; slot : int; timestamp : Time.t; blocks : int }

(* An account update of a transaction that was applied. *)
type update =
  { height : int
  ; tx_hash : string
  ; public_key : string
  ; token : string
  ; balance_change : Bigint.t
  ; authorization : string
  ; events : Field.t array list
  ; actions : Field.t array list
  }

(* An account as a block left it. *)
type account =
  { height : int
  ; balance : Bigint.t
  ; state : Field.t array
  ; action_state : Field.t
  }

let chain =
  {sql| WITH RECURSIVE pending AS (
          (SELECT id, parent_id, height, chain_status
           FROM blocks ORDER BY height DESC, global_slot_since_genesis ASC, id
           LIMIT 1)
          UNION ALL
          SELECT b.id, b.parent_id, b.height, b.chain_status
          FROM blocks b INNER JOIN pending p ON b.id = p.parent_id
          WHERE p.chain_status <> 'canonical'),
        chain AS (
          SELECT id, height FROM pending WHERE height >= $1
          UNION
          SELECT id, height FROM blocks
          WHERE chain_status = 'canonical' AND height >= $1)
  |sql}

(* The fields with the given ids, as a JSON list of decimal strings. *)
let fields ids =
  sprintf
    {sql| (SELECT json_agg(f.field ORDER BY e.i)::text
           FROM unnest(%s) WITH ORDINALITY e(id, i)
           INNER JOIN zkapp_field f ON f.id = e.id) |sql}
    ids

(* The events or actions of an account update, as a JSON list of lists. *)
let events id =
  sprintf
    {sql| COALESCE((
            SELECT json_agg(COALESCE((
                SELECT json_agg(f.field ORDER BY e.i)
                FROM unnest(a.element_ids) WITH ORDINALITY e(id, i)
                INNER JOIN zkapp_field f ON f.id = e.id), '[]') ORDER BY l.i)
            FROM zkapp_events v
            CROSS JOIN unnest(v.element_ids) WITH ORDINALITY l(id, i)
            INNER JOIN zkapp_field_array a ON a.id = l.id
            WHERE v.id = %s), '[]')::text |sql}
    id

let field_array json =
  Yojson.Safe.Util.(convert_each to_string json)
  |> Array.of_list_map ~f:Field.of_string

let field_arrays text =
  Yojson.Safe.from_string text |> Yojson.Safe.Util.convert_each field_array

let bigint = Bigint.of_string

let tip_query =
  Mina_caqti.find_req Caqti_type.int
    Caqti_type.(t4 int int string int)
    ( chain
    ^ {sql| SELECT b.height, b.global_slot_since_genesis, b.timestamp,
                   (SELECT count(*) FROM chain)
            FROM chain c INNER JOIN blocks b ON b.id = c.id
            ORDER BY b.height DESC LIMIT 1 |sql}
    )

let tip (module Conn : Mina_caqti.CONNECTION) ~from =
  let%map.Deferred.Result height, slot, timestamp, blocks =
    Conn.find tip_query from
  in
  { height
  ; slot
  ; timestamp =
      Time.of_span_since_epoch (Time.Span.of_ms (Float.of_string timestamp))
  ; blocks
  }

let updates_query =
  Mina_caqti.collect_req
    Caqti_type.(t3 int string string)
    Caqti_type.(
      t2 (t4 int string string string) (t4 string string string string))
    ( chain
    ^ sprintf
        {sql| SELECT c.height, z.hash, pk.value, t.value, b.balance_change,
                     b.authorization_kind::text, %s, %s
              FROM chain c
              INNER JOIN blocks_zkapp_commands bz
                ON bz.block_id = c.id AND bz.status = 'applied'
              INNER JOIN zkapp_commands z ON z.id = bz.zkapp_command_id
              CROSS JOIN LATERAL unnest(z.zkapp_account_updates_ids)
                WITH ORDINALITY u(id, i)
              INNER JOIN zkapp_account_update a ON a.id = u.id
              INNER JOIN zkapp_account_update_body b ON b.id = a.body_id
              INNER JOIN account_identifiers ai
                ON ai.id = b.account_identifier_id
              INNER JOIN public_keys pk ON pk.id = ai.public_key_id
              INNER JOIN tokens t ON t.id = ai.token_id
              WHERE pk.value = $2 OR t.value = $3
              ORDER BY c.height, bz.sequence_no, u.i |sql}
        (events "b.events_id") (events "b.actions_id") )

(* The updates of the owner and of the accounts of its token, in the order in
   which they were applied. *)
let updates (module Conn : Mina_caqti.CONNECTION) ~from ~owner ~token =
  let%map.Deferred.Result rows =
    Conn.collect_list updates_query (from, owner, token)
  in
  List.map rows
    ~f:(fun
         ( (height, tx_hash, public_key, token)
         , (balance_change, authorization, events, actions) )
       ->
      { height
      ; tx_hash
      ; public_key
      ; token
      ; balance_change = bigint balance_change
      ; authorization
      ; events = field_arrays events
      ; actions = field_arrays actions
      } )

let accounts_query =
  Mina_caqti.collect_req
    Caqti_type.(t3 int string string)
    Caqti_type.(t2 string (t4 int string string string))
    ( chain
    ^ sprintf
        {sql| SELECT pk.value, c.height, aa.balance, %s, f.field
              FROM chain c
              INNER JOIN accounts_accessed aa ON aa.block_id = c.id
              INNER JOIN account_identifiers ai
                ON ai.id = aa.account_identifier_id
              INNER JOIN public_keys pk ON pk.id = ai.public_key_id
              INNER JOIN tokens t ON t.id = ai.token_id
              INNER JOIN zkapp_accounts z ON z.id = aa.zkapp_id
              INNER JOIN zkapp_states s ON s.id = z.app_state_id
              INNER JOIN zkapp_action_states x ON x.id = z.action_state_id
              INNER JOIN zkapp_field f ON f.id = x.element0
              WHERE t.value = $2 AND ($3 = '' OR pk.value = $3)
              ORDER BY c.height |sql}
        (fields
           "ARRAY[s.element0, s.element1, s.element2, s.element3, s.element4, \
            s.element5, s.element6, s.element7]" ) )

(* Every zkApp account of [token], or only that of [public_key], after each
   block that touched it, oldest first. *)
let accounts (module Conn : Mina_caqti.CONNECTION) ~from ~token ?public_key () =
  let%map.Deferred.Result rows =
    Conn.collect_list accounts_query
      (from, token, Option.value public_key ~default:"")
  in
  List.map rows ~f:(fun (public_key, (height, balance, state, action_state)) ->
      ( public_key
      , { height
        ; balance = bigint balance
        ; state = field_array (Yojson.Safe.from_string state)
        ; action_state = Field.of_string action_state
        } ) )
  |> String.Map.of_alist_multi

let staking_ledgers_query =
  Mina_caqti.collect_req Caqti_type.int
    Caqti_type.(t3 int string string)
    ( chain
    ^ {sql| SELECT max(c.height), h.value, e.total_currency
            FROM chain c
            INNER JOIN blocks b ON b.id = c.id
            INNER JOIN epoch_data e ON e.id = b.staking_epoch_data_id
            INNER JOIN snarked_ledger_hashes h ON h.id = e.ledger_hash_id
            GROUP BY h.value, e.total_currency
            ORDER BY 1 |sql}
    )

(* The staking ledgers that the chain used and their total currency, oldest
   first. *)
let staking_ledgers (module Conn : Mina_caqti.CONNECTION) ~from =
  let%map.Deferred.Result rows = Conn.collect_list staking_ledgers_query from in
  List.map rows ~f:(fun ((_ : int), hash, total_currency) ->
      (Ledger_hash.of_base58_check_exn hash, bigint total_currency) )

type t =
  { tip : tip
  ; updates : update list
  ; owner : account list
  ; pause_controller : account list
  ; proposals : account list String.Map.t
  ; staking_ledgers : (Ledger_hash.t * Bigint.t) list
  }

let default_token = Token_id.to_string Token_id.default

let base58 = Public_key.Compressed.to_base58_check

let proposal_token owner =
  Account_id.derive_token_id ~owner:(Account_id.create owner Token_id.default)
  |> Token_id.to_string

let pause_controller (account : account) =
  Vote.public_key ~x:account.state.(1) ~is_odd:account.state.(2)

let load db ~from ~owner =
  let open Deferred.Result.Let_syntax in
  let token = proposal_token owner in
  let account public_key =
    let public_key = base58 public_key in
    let%map accounts = accounts db ~from ~token:default_token ~public_key () in
    Map.find accounts public_key |> Option.value ~default:[]
  in
  let%bind tip = tip db ~from in
  let%bind updates = updates db ~from ~owner:(base58 owner) ~token in
  let%bind owner = account owner in
  let%bind pause_controller =
    match Option.map (List.last owner) ~f:pause_controller with
    | Some (Ok public_key) ->
        account public_key
    | Some (Error _) | None ->
        return []
  in
  let%bind proposals = accounts db ~from ~token () in
  let%map staking_ledgers = staking_ledgers db ~from in
  { tip; updates; owner; pause_controller; proposals; staking_ledgers }
