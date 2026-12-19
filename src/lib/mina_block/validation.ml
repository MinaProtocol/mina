(* TODO: refactor
   - validations need to be simplified and merged
     - also need to think if data-carrying validations makes sense or not
   - initial validation properties should all be combined, with different validation entrypoints for each use case
   - frontier validation needs re-thought
*)

open Async_kernel
open Core_kernel
open Mina_base
open Mina_state
open Consensus.Data
include Validation_types

module type CONTEXT = sig
  val logger : Logger.t

  val constraint_constants : Genesis_constants.Constraint_constants.t

  val consensus_constants : Consensus.Constants.t
end

let validation (_, v) = v

let header_with_hash (b, _) = b

let header (b, _) = With_hash.data b

let block_with_hash (b, _) = b

let block (b, _) = With_hash.data b

let wrap t : fully_invalid_with_block = (t, fully_invalid)

module Unsafe = struct
  let set_valid_time_received :
         ( [ `Time_received ] * unit Mina_stdlib.Truth.false_t
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t
      -> ( [ `Time_received ] * unit Mina_stdlib.Truth.true_t
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t = function
    | ( (`Time_received, Mina_stdlib.Truth.False)
      , genesis_state
      , proof
      , delta_block_chain
      , frontier_dependencies
      , staged_ledger_diff
      , protocol_versions
      , block_contents ) ->
        ( (`Time_received, Mina_stdlib.Truth.True ())
        , genesis_state
        , proof
        , delta_block_chain
        , frontier_dependencies
        , staged_ledger_diff
        , protocol_versions
        , block_contents )

  let set_valid_proof :
         ( 'time_received
         , 'genesis_state
         , [ `Proof ] * unit Mina_stdlib.Truth.false_t
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t
      -> ( 'time_received
         , 'genesis_state
         , [ `Proof ] * unit Mina_stdlib.Truth.true_t
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t = function
    | ( time_received
      , genesis_state
      , (`Proof, Mina_stdlib.Truth.False)
      , delta_block_chain
      , frontier_dependencies
      , staged_ledger_diff
      , protocol_versions
      , block_contents ) ->
        ( time_received
        , genesis_state
        , (`Proof, Mina_stdlib.Truth.True ())
        , delta_block_chain
        , frontier_dependencies
        , staged_ledger_diff
        , protocol_versions
        , block_contents )

  let set_valid_genesis_state :
         ( 'time_received
         , [ `Genesis_state ] * unit Mina_stdlib.Truth.false_t
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t
      -> ( 'time_received
         , [ `Genesis_state ] * unit Mina_stdlib.Truth.true_t
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t = function
    | ( time_received
      , (`Genesis_state, Mina_stdlib.Truth.False)
      , proof
      , delta_block_chain
      , frontier_dependencies
      , staged_ledger_diff
      , protocol_versions
      , block_contents ) ->
        ( time_received
        , (`Genesis_state, Mina_stdlib.Truth.True ())
        , proof
        , delta_block_chain
        , frontier_dependencies
        , staged_ledger_diff
        , protocol_versions
        , block_contents )

  let set_valid_delta_block_chain :
         ( 'time_received
         , 'genesis_state
         , 'proof
         , [ `Delta_block_chain ]
           * State_hash.t Mina_stdlib.Nonempty_list.t Mina_stdlib.Truth.false_t
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t
      -> State_hash.t Mina_stdlib.Nonempty_list.t
      -> ( 'time_received
         , 'genesis_state
         , 'proof
         , [ `Delta_block_chain ]
           * State_hash.t Mina_stdlib.Nonempty_list.t Mina_stdlib.Truth.true_t
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t =
   fun validation hashes ->
    match validation with
    | ( time_received
      , genesis_state
      , proof
      , (`Delta_block_chain, Mina_stdlib.Truth.False)
      , frontier_dependencies
      , staged_ledger_diff
      , protocol_versions
      , block_contents ) ->
        ( time_received
        , genesis_state
        , proof
        , (`Delta_block_chain, Mina_stdlib.Truth.True hashes)
        , frontier_dependencies
        , staged_ledger_diff
        , protocol_versions
        , block_contents )

  let set_valid_frontier_dependencies :
         ( 'time_received
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , [ `Frontier_dependencies ] * unit Mina_stdlib.Truth.false_t
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t
      -> ( 'time_received
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , [ `Frontier_dependencies ] * unit Mina_stdlib.Truth.true_t
         , 'staged_ledger_diff
         , 'protocol_versions
         , 'block_contents )
         t = function
    | ( time_received
      , genesis_state
      , proof
      , delta_block_chain
      , (`Frontier_dependencies, Mina_stdlib.Truth.False)
      , staged_ledger_diff
      , protocol_versions
      , block_contents ) ->
        ( time_received
        , genesis_state
        , proof
        , delta_block_chain
        , (`Frontier_dependencies, Mina_stdlib.Truth.True ())
        , staged_ledger_diff
        , protocol_versions
        , block_contents )

  let set_valid_staged_ledger_diff :
         ( 'time_received
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.false_t
         , 'protocol_versions
         , 'block_contents )
         t
      -> ( 'time_received
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.true_t
         , 'protocol_versions
         , 'block_contents )
         t = function
    | ( time_received
      , genesis_state
      , proof
      , delta_block_chain
      , frontier_dependencies
      , (`Staged_ledger_diff, Mina_stdlib.Truth.False)
      , protocol_versions
      , block_contents ) ->
        ( time_received
        , genesis_state
        , proof
        , delta_block_chain
        , frontier_dependencies
        , (`Staged_ledger_diff, Mina_stdlib.Truth.True ())
        , protocol_versions
        , block_contents )

  let set_valid_protocol_versions :
         ( 'time_received
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , [ `Protocol_versions ] * unit Mina_stdlib.Truth.false_t
         , 'block_contents )
         t
      -> ( 'time_received
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , [ `Protocol_versions ] * unit Mina_stdlib.Truth.true_t
         , 'block_contents )
         t = function
    | ( time_received
      , genesis_state
      , proof
      , delta_block_chain
      , frontier_dependencies
      , staged_ledger_diff
      , (`Protocol_versions, Mina_stdlib.Truth.False)
      , block_contents ) ->
        ( time_received
        , genesis_state
        , proof
        , delta_block_chain
        , frontier_dependencies
        , staged_ledger_diff
        , (`Protocol_versions, Mina_stdlib.Truth.True ())
        , block_contents )

  let set_valid_block_contents :
         ( 'time_received
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , [ `Block_contents ] * unit Mina_stdlib.Truth.false_t )
         t
      -> ( 'time_received
         , 'genesis_state
         , 'proof
         , 'delta_block_chain
         , 'frontier_dependencies
         , 'staged_ledger_diff
         , 'protocol_versions
         , [ `Block_contents ] * unit Mina_stdlib.Truth.true_t )
         t = function
    | ( time_received
      , genesis_state
      , proof
      , delta_block_chain
      , frontier_dependencies
      , staged_ledger_diff
      , protocol_versions
      , (`Block_contents, Mina_stdlib.Truth.False) ) ->
        ( time_received
        , genesis_state
        , proof
        , delta_block_chain
        , frontier_dependencies
        , staged_ledger_diff
        , protocol_versions
        , (`Block_contents, Mina_stdlib.Truth.True ()) )
end

let validate_time_received ~(precomputed_values : Precomputed_values.t)
    ~time_received (t, validation) =
  let consensus_state =
    t |> With_hash.data |> Header.protocol_state
    |> Protocol_state.consensus_state
  in
  let constants = precomputed_values.consensus_constants in
  let received_unix_timestamp =
    Block_time.to_span_since_epoch time_received |> Block_time.Span.to_ms
  in
  match
    Consensus.Hooks.received_at_valid_time ~constants consensus_state
      ~time_received:received_unix_timestamp
  with
  | Ok () ->
      Ok (t, Unsafe.set_valid_time_received validation)
  | Error err ->
      Error (`Invalid_time_received err)

let skip_time_received_validation `This_block_was_not_received_via_gossip
    (t, validation) =
  (t, Unsafe.set_valid_time_received validation)

let validate_genesis_protocol_state ~genesis_state_hash (t, validation) =
  let state = t |> With_hash.data |> Header.protocol_state in
  if
    State_hash.equal
      (Protocol_state.genesis_state_hash state)
      genesis_state_hash
  then Ok (t, Unsafe.set_valid_genesis_state validation)
  else Error `Invalid_genesis_protocol_state

let skip_genesis_protocol_state_validation `This_block_was_generated_internally
    (t, validation) =
  (t, Unsafe.set_valid_genesis_state validation)

let reset_genesis_protocol_state_validation (block_with_hash, validation) =
  match validation with
  | ( time_received
    , (`Genesis_state, Mina_stdlib.Truth.True ())
    , proof
    , delta_block_chain
    , frontier_dependencies
    , staged_ledger_diff
    , protocol_versions
    , block_contents ) ->
      ( block_with_hash
      , ( time_received
        , (`Genesis_state, Mina_stdlib.Truth.False)
        , proof
        , delta_block_chain
        , frontier_dependencies
        , staged_ledger_diff
        , protocol_versions
        , block_contents ) )
  | _ ->
      failwith "why can't this be refuted?"

let validate_proofs ~verifier ~genesis_state_hash tvs =
  let to_verify =
    List.filter_map tvs ~f:(fun (t, _validation) ->
        if
          State_hash.equal
            (State_hash.With_state_hashes.state_hash t)
            genesis_state_hash
        then
          (* Don't require a valid proof for the genesis block, since the
             peer may not have one.
          *)
          None
        else
          let header = With_hash.data t in
          Some
            (Blockchain_snark.Blockchain.create
               ~state:(Header.protocol_state header)
               ~proof:(Header.protocol_state_proof header) ) )
  in
  match%map.Deferred
    match to_verify with
    | [] ->
        (* Skip calling the verifier, nothing here to verify. *)
        return (Ok (Ok ()))
    | _ ->
        Verifier.verify_blockchain_snarks verifier to_verify
  with
  | Ok (Ok ()) ->
      Ok
        (List.map tvs ~f:(fun (t, validation) ->
             (t, Unsafe.set_valid_proof validation) ) )
  | Ok (Error err) ->
      Error (`Invalid_proof err)
  | Error e ->
      Error (`Verifier_error e)

let validate_single_proof ~verifier ~genesis_state_hash t =
  let open Deferred.Result.Let_syntax in
  let%map res = validate_proofs ~verifier ~genesis_state_hash [ t ] in
  List.hd_exn res

let skip_proof_validation `This_block_was_generated_internally (t, validation) =
  (t, Unsafe.set_valid_proof validation)

let extract_delta_block_chain_witness = function
  | ( _
    , _
    , _
    , (`Delta_block_chain, Mina_stdlib.Truth.True delta_block_chain_witness)
    , _
    , _
    , _
    , _ ) ->
      delta_block_chain_witness
  | _ ->
      failwith "why can't this be refuted?"

let validate_delta_block_chain (t, validation) =
  let header = t |> With_hash.data in
  match
    Transition_chain_verifier.verify
      ~target_hash:
        (header |> Header.protocol_state |> Protocol_state.previous_state_hash)
      ~transition_chain_proof:(Header.delta_block_chain_proof header)
  with
  | Some hashes ->
      Ok (t, Unsafe.set_valid_delta_block_chain validation hashes)
  | None ->
      Error `Invalid_delta_block_chain_proof

let skip_delta_block_chain_validation `This_block_was_not_received_via_gossip
    (t, validation) =
  let previous_protocol_state_hash =
    t |> With_hash.data |> Header.protocol_state
    |> Protocol_state.previous_state_hash
  in
  ( t
  , Unsafe.set_valid_delta_block_chain validation
      (Mina_stdlib.Nonempty_list.singleton previous_protocol_state_hash) )

let validate_frontier_dependencies ~to_header
    ~context:(module Context : CONTEXT) ~root_consensus_state
    ~is_block_in_frontier (t, validation) =
  let module Context = struct
    include Context

    let logger =
      Logger.extend logger
        [ ( "selection_context"
          , `String "Mina_block.Validation.validate_frontier_dependencies" )
        ]
  end in
  let open Result.Let_syntax in
  let hash = State_hash.With_state_hashes.state_hash t in
  let protocol_state = Fn.compose Header.protocol_state to_header in
  let parent_hash =
    Protocol_state.previous_state_hash (protocol_state @@ With_hash.data t)
  in
  let consensus_state =
    Fn.compose Protocol_state.consensus_state protocol_state
  in
  let%bind () =
    Result.ok_if_true
      (not @@ is_block_in_frontier hash)
      ~error:`Already_in_frontier
  in
  let%bind () =
    (* need pervasive (=) in scope for comparing polymorphic variant *)
    let ( = ) = Stdlib.( = ) in
    Result.ok_if_true
      ( `Take
      = Consensus.Hooks.select
          ~context:(module Context)
          ~existing:root_consensus_state
          ~candidate:(With_hash.map ~f:consensus_state t) )
      ~error:`Not_selected_over_frontier_root
  in
  let%map () =
    Result.ok_if_true
      (is_block_in_frontier parent_hash)
      ~error:`Parent_missing_from_frontier
  in
  (t, Unsafe.set_valid_frontier_dependencies validation)

let skip_frontier_dependencies_validation
    (_ :
      [ `This_block_belongs_to_a_detached_subtree
      | `This_block_was_loaded_from_persistence ] ) (t, validation) =
  (t, Unsafe.set_valid_frontier_dependencies validation)

let reset_frontier_dependencies_validation (transition_with_hash, validation) =
  match validation with
  | ( time_received
    , genesis_state
    , proof
    , delta_block_chain
    , (`Frontier_dependencies, Mina_stdlib.Truth.True ())
    , staged_ledger_diff
    , protocol_versions
    , block_contents ) ->
      ( transition_with_hash
      , ( time_received
        , genesis_state
        , proof
        , delta_block_chain
        , (`Frontier_dependencies, Mina_stdlib.Truth.False)
        , staged_ledger_diff
        , protocol_versions
        , block_contents ) )
  | _ ->
      failwith "why can't this be refuted?"

(** The paths at which the leaves of two JSON values differ. *)
let rec json_diff_paths ~path (expected : Yojson.Safe.t) (actual : Yojson.Safe.t)
    =
  match (expected, actual) with
  | `Assoc xs, `Assoc ys
    when List.equal String.equal (List.map ~f:fst xs) (List.map ~f:fst ys) ->
      List.concat
      @@ List.map2_exn xs ys ~f:(fun (key, x) (_, y) ->
             json_diff_paths ~path:(path ^ "." ^ key) x y )
  | `List xs, `List ys when List.length xs = List.length ys ->
      List.concat_mapi (List.zip_exn xs ys) ~f:(fun i (x, y) ->
          json_diff_paths ~path:(sprintf "%s[%d]" path i) x y )
  | _ ->
      if Yojson.Safe.equal expected actual then [] else [ path ]

(** Rebuild the protocol state of a block from its parent and the result of
    applying its staged ledger diff, and check that the block's protocol
    state matches it. Only the inputs private to the block producer are taken
    from the block (see [Consensus.Hooks.expected_protocol_state]).

    The blockchain SNARK already constrains most of these fields, so this
    check is redundant while the proof system is sound; it guards the chain
    if that assumption fails. The genesis ledger hash is not constrained by
    the SNARK; it is checked against the parent's, which is what
    [Block_producer.generate_next_state] sets. The timestamp is not
    constrained either, and is taken from the block: block producers usually
    set it to the start of the block's slot, but canonical mainnet blocks
    exist that do not.
*)
let check_protocol_state ~logger ~constraint_constants ~parent_protocol_state
    ~parent_state_hash ~ledger_proof_statement ~staged_ledger_hash
    ~body_reference protocol_state =
  let parent_blockchain_state =
    Protocol_state.blockchain_state parent_protocol_state
  in
  let ledger_proof_statement, supply_increase =
    match ledger_proof_statement with
    | Some (statement : Snarked_ledger_state.t) ->
        (statement, statement.supply_increase)
    | None ->
        ( Blockchain_state.ledger_proof_statement parent_blockchain_state
        , Currency.Amount.Signed.zero )
  in
  let blockchain_state =
    Blockchain_state.create_value ~staged_ledger_hash
      ~genesis_ledger_hash:
        (Blockchain_state.genesis_ledger_hash parent_blockchain_state)
      ~timestamp:
        (Blockchain_state.timestamp
           (Protocol_state.blockchain_state protocol_state) )
      ~body_reference ~ledger_proof_statement
  in
  match
    Consensus_state_hooks.expected_protocol_state ~constraint_constants
      ~previous_protocol_state:parent_protocol_state
      ~previous_protocol_state_hash:parent_state_hash ~blockchain_state
      ~supply_increase ~candidate:protocol_state ~logger
  with
  | Error e ->
      Error (Error.tag e ~tag:"Could not compute the expected protocol state")
  | Ok expected ->
      if Protocol_state.Value.equal expected protocol_state then Ok ()
      else
        let fields =
          json_diff_paths ~path:"protocol_state"
            (Protocol_state.value_to_yojson expected)
            (Protocol_state.value_to_yojson protocol_state)
        in
        Error
          (Error.create "Protocol state differs from the expected state at"
             fields [%sexp_of: string list] )

let body_matches_reference ~header body =
  Blake2.equal
    ( Header.protocol_state header
    |> Protocol_state.blockchain_state |> Blockchain_state.body_reference )
    (Staged_ledger_diff.Body.compute_reference
       ~tag:Mina_net2.Bitswap_tag.(to_enum Body)
       body )

(* The minimum fee is each node's own policy for the commands that it relays,
   so it doesn't make a block invalid. *)
let check_commands_well_formed ~genesis_constants body =
  let errors =
    Staged_ledger_diff.Body.staged_ledger_diff body
    |> Staged_ledger_diff.commands
    |> List.concat_map ~f:(fun { With_status.data = command; _ } ->
           User_command.check_well_formedness ~genesis_constants command
           |> Result.error |> Option.value ~default:[] )
    |> List.filter ~f:(function
         | User_command.Well_formedness_error.Insufficient_fee ->
             false
         | _ ->
             true )
  in
  if List.is_empty errors then Ok () else Error errors

(* The minimum fee is each node's own policy for the commands that it relays,
   so it doesn't make a block invalid. *)
let check_transactions_well_formed ~genesis_constants transactions =
  let errors =
    List.concat_map transactions ~f:(fun { With_status.data; _ } ->
        Mina_transaction.Transaction.check_well_formedness ~genesis_constants
          data
        |> Result.error |> Option.value ~default:[] )
    |> List.filter ~f:(function
         | User_command.Well_formedness_error.Insufficient_fee ->
             false
         | _ ->
             true )
  in
  if List.is_empty errors then Ok ()
  else
    Or_error.error "Ill-formed commands" errors
      [%sexp_of: User_command.Well_formedness_error.t list]

let check_timestamp header =
  let timestamp =
    Header.protocol_state header
    |> Protocol_state.blockchain_state |> Blockchain_state.timestamp
  in
  match Block_time.to_time_opt timestamp with
  | Some (_ : Time.t) ->
      Ok ()
  | None ->
      Or_error.errorf "Timestamp %s is out of range"
        (Block_time.to_string_exn timestamp)

let validate_block_contents
    ~precomputed_values:
      { Precomputed_values.constraint_constants; genesis_constants; _ }
    (t, validation) =
  let open Result.Let_syntax in
  let block = With_hash.data t in
  let header = Block.header block in
  let body = Block.body block in
  let%bind () =
    Result.ok_if_true
      (body_matches_reference ~header
         (Staged_ledger_diff.Body.read_all_proofs_from_disk body) )
      ~error:`Invalid_body_reference
  in
  let%map () =
    Result.map_error ~f:(fun error -> `Invalid_block_contents error)
    @@ let%bind.Or_error () = check_timestamp header in
       let%bind.Or_error (_ : Mina_transaction.Transaction.t With_status.t list)
           =
         Block.transactions_or_error ~constraint_constants block
       in
       check_commands_well_formed ~genesis_constants body
       |> Result.map_error ~f:(fun errors ->
              Error.create "Ill-formed commands" errors
                [%sexp_of: User_command.Well_formedness_error.t list] )
  in
  (t, Unsafe.set_valid_block_contents validation)

type checked_contents =
  { header : Header.t; body : Staged_ledger_diff.Body.t Lazy.t }

let check_contents_impl
    ~precomputed_values:
      { Precomputed_values.constraint_constants; genesis_constants; _ } block =
  let open Result.Let_syntax in
  let header = Block.Stable.Latest.header block in
  let%bind () =
    Result.ok_if_true
      (body_matches_reference ~header (Block.Stable.Latest.body block))
      ~error:`Invalid_body_reference
  in
  Result.map_error ~f:(fun error -> `Invalid_block_contents error)
  @@ let%bind.Or_error () = check_timestamp header in
     let%bind.Or_error transactions =
       Block.Stable.Latest.transactions_or_error ~constraint_constants block
     in
     check_transactions_well_formed ~genesis_constants transactions

let check_contents ~precomputed_values block =
  let%map.Result () =
    check_contents_impl ~precomputed_values
      (Block.read_all_proofs_from_disk block)
  in
  { header = Block.header block; body = Lazy.from_val (Block.body block) }

let check_stable_contents ~precomputed_values ~signature_kind ~proof_cache_db
    block =
  let%map.Result () = check_contents_impl ~precomputed_values block in
  { header = Block.Stable.Latest.header block
  ; body =
      lazy
        (Staged_ledger_diff.Body.write_all_proofs_to_disk ~signature_kind
           ~proof_cache_db
           (Block.Stable.Latest.body block) )
  }

let with_contents { header; body } (header_with_hash, validation) =
  if
    not
      (Protocol_state.Value.equal
         (Header.protocol_state header)
         (Header.protocol_state (With_hash.data header_with_hash)) )
  then failwith "with_contents: the contents were checked for another header" ;
  ( With_hash.map header_with_hash ~f:(fun header ->
        Block.create ~header ~body:(Lazy.force body) )
  , Unsafe.set_valid_block_contents validation )

let block_contents_error_to_error = function
  | `Invalid_body_reference ->
      Error.of_string "invalid body reference"
  | `Invalid_block_contents error ->
      Error.tag error ~tag:"invalid block contents"

let validate_staged_ledger_diff ?skip_staged_ledger_verification ~logger
    ~get_completed_work ~precomputed_values ~verifier ~parent_staged_ledger
    ~parent_protocol_state ?transaction_pool_proxy (t, validation) =
  [%log internal] "Validate_staged_ledger_diff" ;
  let block = With_hash.data t in
  let header = Block.header block in
  let protocol_state = Header.protocol_state header in
  let blockchain_state = Protocol_state.blockchain_state protocol_state in
  let consensus_state = Protocol_state.consensus_state protocol_state in
  let global_slot = Consensus_state.global_slot_since_genesis consensus_state in
  let body = Block.body block in
  let apply_start_time = Core.Time.now () in
  let body_reference = Blockchain_state.body_reference blockchain_state in
  let parent_body_hash =
    Protocol_state.(Body.hash @@ body parent_protocol_state)
  in
  let parent_state_hash =
    (Protocol_state.hashes_with_body parent_protocol_state
       ~body_hash:parent_body_hash )
      .state_hash
  in
  let%bind.Deferred.Result ( `Ledger_proof proof_opt
                           , `Staged_ledger transitioned_staged_ledger
                           , `Accounts_created accounts_created
                           , `Pending_coinbase_update _ ) =
    Staged_ledger.apply ?skip_verification:skip_staged_ledger_verification
      ~get_completed_work
      ~constraint_constants:
        precomputed_values.Precomputed_values.constraint_constants ~global_slot
      ~logger ~verifier parent_staged_ledger
      (Staged_ledger_diff.Body.staged_ledger_diff body)
      ~current_state_view:
        Mina_state.Protocol_state.(Body.view @@ body parent_protocol_state)
      ~state_and_body_hash:(parent_state_hash, parent_body_hash)
      ~coinbase_receiver:(Consensus_state.coinbase_receiver consensus_state)
      ~supercharge_coinbase:
        (Consensus_state.supercharge_coinbase consensus_state)
      ~zkapp_cmd_limit_hardcap:
        precomputed_values.Precomputed_values.genesis_constants
          .zkapp_cmd_limit_hardcap
      ~signature_kind:Mina_signature_kind.t_DEPRECATED ?transaction_pool_proxy
    |> Deferred.Result.map_error ~f:(fun e ->
           `Staged_ledger_application_failed e )
  in
  let staged_ledger_hash_opt =
    match skip_staged_ledger_verification with
    | Some `All ->
        None
    | _ ->
        [%log internal] "Hash_new_staged_ledger" ;
        let hash = Staged_ledger.hash transitioned_staged_ledger in
        [%log internal] "Hash_new_staged_ledger_done" ;
        Some hash
  in
  [%log debug]
    ~metadata:
      [ ( "time_elapsed"
        , `Float Core.Time.(Span.to_ms @@ diff (now ()) apply_start_time) )
      ]
    "Staged_ledger.apply takes $time_elapsed" ;
  let snarked_ledger_hash =
    match proof_opt with
    | None ->
        (*There was no proof emitted, snarked ledger hash shouldn't change*)
        Protocol_state.snarked_ledger_hash parent_protocol_state
    | Some proof ->
        Mina_state.Snarked_ledger_state.snarked_ledger_hash
        @@ Ledger_proof.Cached.statement proof
  in
  let staged_ledger_hash_check staged_ledger_hash =
    if
      Staged_ledger_hash.equal staged_ledger_hash
        (Blockchain_state.staged_ledger_hash blockchain_state)
    then Ok ()
    else Error `Incorrect_target_staged_ledger_hash
  in
  let snarked_ledger_hash_check =
    if
      Frozen_ledger_hash.equal snarked_ledger_hash
        (Blockchain_state.snarked_ledger_hash blockchain_state)
    then Ok ()
    else Error `Incorrect_target_snarked_ledger_hash
  in
  let protocol_state_check =
    let check_start_time = Core.Time.now () in
    let result =
      check_protocol_state ~logger
        ~constraint_constants:
          precomputed_values.Precomputed_values.constraint_constants
        ~parent_protocol_state ~parent_state_hash
        ~ledger_proof_statement:
          (Option.map proof_opt ~f:Ledger_proof.Cached.statement)
        ~staged_ledger_hash:
          (Option.value staged_ledger_hash_opt
             ~default:(Blockchain_state.staged_ledger_hash blockchain_state) )
        ~body_reference protocol_state
    in
    [%log debug]
      ~metadata:
        [ ( "time_elapsed"
          , `Float Core.Time.(Span.to_us @@ diff (now ()) check_start_time) )
        ; ("ok", `Bool (Result.is_ok result))
        ]
      "Protocol state check takes $time_elapsed us" ;
    Result.map_error result ~f:(fun e ->
        [%log error] "Block's protocol state is not the expected one: $error"
          ~metadata:
            [ ("error", Error_json.error_to_yojson e)
            ; ( "state_hash"
              , State_hash.to_yojson (State_hash.With_state_hashes.state_hash t)
              )
            ] ;
        `Incorrect_protocol_state e )
  in
  let hash_errors =
    match staged_ledger_hash_opt with
    | Some hash ->
        [ staged_ledger_hash_check hash
        ; snarked_ledger_hash_check
        ; protocol_state_check
        ]
    | None ->
        [ snarked_ledger_hash_check; protocol_state_check ]
  in
  Deferred.return
  @@
  match Result.combine_errors_unit hash_errors with
  | Ok () ->
      Ok
        ( `Just_emitted_a_proof (Option.is_some proof_opt)
        , `Block_with_validation
            (t, Unsafe.set_valid_staged_ledger_diff validation)
        , `Staged_ledger transitioned_staged_ledger
        , `Accounts_created accounts_created )
  | Error errors ->
      Error (`Invalid_staged_ledger_diff errors)

let validate_staged_ledger_hash
    (`Staged_ledger_already_materialized staged_ledger_hash) (t, validation) =
  let state =
    t |> With_hash.data |> Block.header |> Header.protocol_state
    |> Protocol_state.blockchain_state
  in
  if
    Staged_ledger_hash.equal staged_ledger_hash
      (Blockchain_state.staged_ledger_hash state)
  then Ok (t, Unsafe.set_valid_staged_ledger_diff validation)
  else Error `Staged_ledger_hash_mismatch

let skip_staged_ledger_diff_validation `This_block_has_a_trusted_staged_ledger
    (t, validation) =
  (t, Unsafe.set_valid_staged_ledger_diff validation)

let reset_staged_ledger_diff_validation (transition_with_hash, validation) =
  match validation with
  | ( time_received
    , genesis_state
    , proof
    , delta_block_chain
    , frontier_dependencies
    , (`Staged_ledger_diff, Mina_stdlib.Truth.True ())
    , protocol_versions
    , block_contents ) ->
      ( transition_with_hash
      , ( time_received
        , genesis_state
        , proof
        , delta_block_chain
        , frontier_dependencies
        , (`Staged_ledger_diff, Mina_stdlib.Truth.False)
        , protocol_versions
        , block_contents ) )
  | _ ->
      failwith "why can't this be refuted?"

let validate_protocol_versions (t, validation) =
  let { Header.valid_current; valid_next; matches_daemon } =
    t |> With_hash.data |> Header.protocol_version_status
  in
  if not (valid_current && valid_next) then Error `Invalid_protocol_version
  else if not matches_daemon then Error `Mismatched_protocol_version
  else Ok (t, Unsafe.set_valid_protocol_versions validation)

let skip_protocol_versions_validation `This_block_has_valid_protocol_versions
    (t, validation) =
  (t, Unsafe.set_valid_protocol_versions validation)

let with_body (header_with_hash, validation) body =
  ( With_hash.map ~f:(fun header -> Block.create ~header ~body) header_with_hash
  , validation )

let validate_genesis_protocol_state_block ~genesis_state_hash (b, v) =
  let%map.Result _, v =
    validate_genesis_protocol_state ~genesis_state_hash
      (With_hash.map ~f:Block.header b, v)
  in
  (b, v)

let wrap_header t : fully_invalid_with_header = (t, fully_invalid)

let to_header
    ( b
    , ( time_received
      , genesis_state
      , proof
      , delta_block_chain
      , frontier_dependencies
      , staged_ledger_diff
      , protocol_versions
      , _ ) ) =
  ( With_hash.map ~f:Block.header b
  , ( time_received
    , genesis_state
    , proof
    , delta_block_chain
    , frontier_dependencies
    , staged_ledger_diff
    , protocol_versions
    , (`Block_contents, Mina_stdlib.Truth.False) ) )
