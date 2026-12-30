open Async
open Mina_base

(* Re-export types and functions from the shared mina_graphql_client library *)
module Graphql = Mina_graphql_client.Queries
include Mina_graphql_client.Types
include Mina_graphql_client.Client

(* Helper to convert Deferred.Or_error to Malleable_error *)
let lift f = f |> Deferred.bind ~f:Malleable_error.or_hard_error

(* must_* wrappers that convert Deferred.Or_error to Malleable_error *)
let must_get_peer_id ~logger node_uri = get_peer_id ~logger node_uri |> lift

let must_get_global_slot_since_hard_fork ~logger node_uri =
  get_global_slot_since_hard_fork ~logger node_uri |> lift

let must_get_best_chain ?max_length ~logger node_uri =
  get_best_chain ?max_length ~logger node_uri |> lift

let must_get_account_data ~logger node_uri ~account_id =
  get_account_data ~logger node_uri ~account_id |> lift

let must_send_online_payment ~logger t ~sender_pub_key ~receiver_pub_key ~amount
    ~fee =
  send_online_payment ~logger t ~sender_pub_key ~receiver_pub_key ~amount ~fee
  |> lift

let must_send_delegation ~logger node_uri ~sender_pub_key
    ~(receiver_pub_key : Account.key) ~fee =
  send_delegation ~logger node_uri ~sender_pub_key ~receiver_pub_key ~fee
  |> lift

let must_send_payment_with_raw_sig ~logger node_uri ~sender_pub_key
    ~receiver_pub_key ~amount ~fee ~nonce ~memo
    ~(valid_until : Mina_numbers.Global_slot_since_genesis.t) ~raw_signature =
  send_payment_with_raw_sig ~logger node_uri ~sender_pub_key ~receiver_pub_key
    ~amount ~fee ~nonce ~memo
    ~(valid_until : Mina_numbers.Global_slot_since_genesis.t)
    ~raw_signature
  |> lift

(** Sign and send [repeat_count] payments, one every [repeat_delay_ms], taking
    the [senders] in turn. Returns once all of them are sent. One that fails is
    logged and skipped, except for the first: if it fails, so does the whole
    call. *)
let send_test_payments ~(repeat_count : Unsigned.UInt32.t)
    ~(repeat_delay_ms : Unsigned.UInt32.t) ~logger ~signature_kind node_uri
    ~(senders : Signature_lib.Private_key.t list)
    ~(receiver_pub_key : Account.key) ~amount ~fee =
  let open Core in
  let open Async in
  [%log info] "Sending a series of test payments"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  (* Use a null logger, to avoid logging each request several times, for
     potentially thousands of payments. *)
  let request_logger = Logger.null () in
  (* each sender has its own queue holding its next nonce, if known, so that
     its payments are sent in nonce order *)
  let senders =
    Array.of_list_map senders ~f:(fun private_key ->
        ( Signature_lib.Keypair.of_private_key_exn private_key
        , Throttle.Sequencer.create (ref None) ) )
  in
  let send_payment i =
    let sender_keypair, queue = senders.(i % Array.length senders) in
    Throttle.enqueue queue (fun next_nonce ->
        let%map.Deferred result =
          let open Deferred.Or_error.Let_syntax in
          let%bind nonce =
            match !next_nonce with
            | Some nonce ->
                return nonce
            | None ->
                let account_id =
                  Account_id.create
                    (Signature_lib.Public_key.compress sender_keypair.public_key)
                    Token_id.default
                in
                let%map { nonce; inferred_nonce; _ } =
                  get_account_data ~logger:request_logger node_uri ~account_id
                in
                Option.value inferred_nonce ~default:nonce
          in
          let%map (_ : signed_command_result) =
            sign_and_send_payment ~logger:request_logger node_uri
              ~sender_keypair ~receiver_pub_key ~amount ~fee ~nonce ~memo:""
              ~valid_until:Mina_numbers.Global_slot_since_genesis.max_value
              ~signature_kind
          in
          Account.Nonce.succ nonce
        in
        (* after a failure, ask the node for the nonce again *)
        next_nonce := Or_error.ok result ;
        Or_error.map result ~f:ignore )
  in
  let start = Time.now () in
  let repeat_delay =
    Time.Span.of_ms (Float.of_int (Unsigned.UInt32.to_int repeat_delay_ms))
  in
  let%bind.Deferred.Or_error () = send_payment 0 in
  [%log info] "Sent the first test payment" ;
  let%map.Deferred () =
    Deferred.List.iter ~how:`Parallel
      (List.range 1 (Unsigned.UInt32.to_int repeat_count))
      ~f:(fun i ->
        let%bind.Deferred () =
          at (Time.add start (Time.Span.scale repeat_delay (Float.of_int i)))
        in
        match%map.Deferred send_payment i with
        | Ok () ->
            ()
        | Error err ->
            [%log warn] "Could not send test payment $index: $error"
              ~metadata:
                [ ("index", `Int i); ("error", Error_json.error_to_yojson err) ]
        )
  in
  [%log info] "Finished sending test payments" ;
  Ok ()

let must_send_test_payments ~repeat_count ~repeat_delay_ms ~logger
    ~signature_kind t ~senders ~receiver_pub_key ~amount ~fee =
  send_test_payments ~repeat_count ~repeat_delay_ms ~logger ~signature_kind t
    ~senders ~receiver_pub_key ~amount ~fee
  |> lift

let must_set_snark_worker ~logger t ~new_snark_pub_key =
  set_snark_worker ~logger t ~new_snark_pub_key |> lift

let must_set_snark_work_fee ~logger t ~new_snark_work_fee =
  set_snark_work_fee ~logger t ~new_snark_work_fee |> lift

let must_get_detailed_best_chain ?max_length ~logger node_uri =
  get_detailed_best_chain ?max_length ~logger node_uri |> lift

let export_genesis_ledger ~logger node_uri =
  let open Deferred.Let_syntax in
  [%log info] "Exporting genesis ledger"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let q = Graphql.Genesis_ledger_export.(make @@ makeVariables ()) in
  let%bind response =
    exec_graphql_request ~logger ~node_uri ~query_name:"fork_config" q
  in
  Result.bind response (fun r ->
      (r.Graphql.Genesis_ledger_export.fork_config :> Yojson.Safe.t)
      |> Runtime_config.of_yojson
      |> Result.map_error (fun msg -> Core.Error.of_string msg) )
  |> Malleable_error.or_hard_error
