open Async_kernel
open Core_kernel
open Mina_base
open Mina_state
open Mina_block
open Network_peer

module type CONTEXT = sig
  val logger : Logger.t

  val precomputed_values : Precomputed_values.t

  val constraint_constants : Genesis_constants.Constraint_constants.t

  val consensus_constants : Consensus.Constants.t
end

let validate_header_is_relevant ~context:(module Context : CONTEXT) ~frontier
    ~slot_chain_end header_with_hash =
  let open Result.Let_syntax in
  let module Context = struct
    include Context

    let logger =
      Logger.extend logger
        [ ("selection_context", `String "Transition_handler.Validator") ]
  end in
  let transition_hash =
    State_hash.With_state_hashes.state_hash header_with_hash
  in
  [%log' internal Context.logger] "Validate_transition" ;
  let get_consensus_constants h =
    Mina_block.Header.protocol_state h |> Protocol_state.consensus_state
  in
  let header = With_hash.data header_with_hash in
  let block_slot =
    Consensus.Data.Consensus_state.curr_global_slot
    @@ Protocol_state.consensus_state
    @@ Header.protocol_state header
  in
  let%bind () =
    match slot_chain_end with
    | Some slot_chain_end
      when Mina_numbers.Global_slot_since_hard_fork.(
             block_slot >= slot_chain_end) ->
        [%log' internal Context.logger] "Block after slot_chain_end, rejecting" ;
        Result.fail `Block_after_after_stop_slot
    | None | Some _ ->
        Result.return ()
  in
  let blockchain_length = Mina_block.Header.blockchain_length header in
  let root_breadcrumb = Transition_frontier.root frontier in
  [%log' internal Context.logger] "@block_metadata"
    ~metadata:
      [ ("blockchain_length", Mina_numbers.Length.to_yojson blockchain_length) ] ;
  [%log' internal Context.logger] "Check_transition_not_in_frontier" ;
  let open Result.Let_syntax in
  let%bind () =
    Option.fold
      (Transition_frontier.find frontier transition_hash)
      ~init:Result.(Ok ())
      ~f:(fun _ _ -> Result.Error (`In_frontier transition_hash))
  in
  [%log' internal Context.logger] "Check_transition_can_be_connected" ;
  Result.ok_if_true
    (Consensus.Hooks.equal_select_status `Take
       (Consensus.Hooks.select
          ~context:(module Context)
          ~existing:
            (Transition_frontier.Breadcrumb.consensus_state_with_hashes
               root_breadcrumb )
          ~candidate:(With_hash.map ~f:get_consensus_constants header_with_hash) ) )
    ~error:`Disconnected

let validate_transition_is_relevant ~context:(module Context : CONTEXT)
    ~frontier ~block_registry ~valid_cb ~slot_tx_end ~slot_chain_end
    enveloped_transition =
  let open Result.Let_syntax in
  [%log' internal Context.logger] "Validate_transition" ;
  let transition =
    Envelope.Incoming.data enveloped_transition
    |> Mina_block.Validation.block_with_hash
  in
  let transition_data = With_hash.data transition in
  let block_slot =
    Consensus.Data.Consensus_state.curr_global_slot
    @@ Protocol_state.consensus_state @@ Header.protocol_state
    @@ Mina_block.header transition_data
  in
  let%bind () =
    match slot_tx_end with
    | Some slot_tx_end
      when Mina_numbers.Global_slot_since_hard_fork.(block_slot >= slot_tx_end)
      ->
        [%log' internal Context.logger]
          "Block after slot_tx_end, validating it is empty" ;
        let staged_ledger_diff =
          Body.staged_ledger_diff @@ body transition_data
        in
        Result.ok_if_true
          (Staged_ledger_diff.is_empty staged_ledger_diff)
          ~error:`Non_empty_staged_ledger_diff_after_stop_slot
    | None | Some _ ->
        Result.(Ok ())
  in
  [%log' internal Context.logger] "Check_transition_not_in_process" ;
  let%bind () =
    Option.fold
      (Block_registry.final_state block_registry enveloped_transition)
      ~init:Result.(Ok ())
      ~f:(fun _ final_state -> Result.Error (`In_process final_state))
  in
  let header_with_hash = With_hash.map ~f:Mina_block.header transition in
  let%map () =
    validate_header_is_relevant
      ~context:(module Context)
      ~frontier ~slot_chain_end header_with_hash
  in
  [%log' internal Context.logger] "Register_transition_for_processing" ;
  (* we expect this to be Ok since we just checked the cache *)
  Block_registry.register_exn block_registry enveloped_transition ~valid_cb

let validate_transition_or_header_is_relevant
    ~context:(module Context : CONTEXT) ~slot_tx_end ~slot_chain_end ~frontier
    ~block_registry ~valid_cb b_or_h =
  match b_or_h with
  | `Block b ->
      Result.map ~f:(fun cached_block -> `Block cached_block)
      @@ validate_transition_is_relevant
           ~context:(module Context)
           ~slot_tx_end ~slot_chain_end ~frontier ~block_registry ~valid_cb b
  | `Header h ->
      let header_with_hash, _ = Envelope.Incoming.data h in
      Result.map ~f:(fun () ->
          Block_registry.register_header block_registry h ~valid_cb ;
          `Header h )
      @@ validate_header_is_relevant
           ~context:(module Context)
           ~slot_chain_end ~frontier header_with_hash

let create_handler_or_raise ~context:(module Context : CONTEXT) ~trust_system
    ~time_controller ~frontier ~on_valid ~block_registry =
  let open Context in
  let module Lru = Core_extended_cache.Lru in
  let outdated_root_cache = Lru.create ~destruct:None 1000 in
  fun (b_or_h, `Valid_cb vc) ->
    let header_with_hash, sender =
      match b_or_h with
      | `Block b ->
          let block_with_hash, _ = Envelope.Incoming.data b in
          ( With_hash.map ~f:Mina_block.header block_with_hash
          , Envelope.Incoming.sender b )
      | `Header h ->
          let header_with_hash, _ = Envelope.Incoming.data h in
          (header_with_hash, Envelope.Incoming.sender h)
    in
    let header = With_hash.data header_with_hash in
    let transition_hash =
      State_hash.With_state_hashes.state_hash header_with_hash
    in
    Internal_tracing.Context_call.with_call_id
      ~tag:"transition_handler_validator"
    @@ fun () ->
    Internal_tracing.with_state_hash transition_hash
    @@ fun () ->
    let slot_tx_end =
      Runtime_config.slot_tx_end
        precomputed_values.Precomputed_values.runtime_config
    in
    let slot_chain_end =
      Runtime_config.slot_chain_end precomputed_values.runtime_config
    in
    match
      validate_transition_or_header_is_relevant
        ~context:(module Context)
        ~frontier ~block_registry ~valid_cb:vc ~slot_tx_end ~slot_chain_end
        b_or_h
    with
    | Ok b_or_h' ->
        let%map () =
          Trust_system.record_envelope_sender trust_system logger sender
            ( Trust_system.Actions.Sent_useful_gossip
            , Some
                ( "external transition $state_hash"
                , [ ("state_hash", State_hash.to_yojson transition_hash)
                  ; ("header", Mina_block.Header.to_yojson header)
                  ] ) )
        in
        let transition_time =
          Mina_block.Header.protocol_state header
          |> Protocol_state.consensus_state
          |> Consensus.Data.Consensus_state.consensus_time
          |> Consensus.Data.Consensus_time.start_time
               ~constants:consensus_constants
          |> Block_time.to_time_exn
        in
        Perf_histograms.add_span ~name:"accepted_transition_remote_latency"
          (Core_kernel.Time.diff
             Block_time.(now time_controller |> to_time_exn)
             transition_time ) ;
        [%log internal] "Validate_transition_done" ;
        on_valid b_or_h'
    | Error err -> (
        (* Every dropped block must answer its callback, or libp2p
           times it out and penalises the sender. *)
        Option.iter vc ~f:(fun vc ->
            Mina_net2.Validation_callback.fire_if_not_already_fired vc
              ( match err with
              | `Non_empty_staged_ledger_diff_after_stop_slot
              | `Block_after_after_stop_slot ->
                  `Reject
              | `In_frontier _ | `In_process _ | `Disconnected ->
                  `Ignore ) ) ;
        match err with
        | `In_frontier _ | `In_process _ ->
            [%log internal] "Failure"
              ~metadata:[ ("reason", `String "In_frontier or In_process") ] ;
            Trust_system.record_envelope_sender trust_system logger sender
              ( Trust_system.Actions.Sent_old_gossip
              , Some
                  ( "external transition with state hash $state_hash"
                  , [ ("state_hash", State_hash.to_yojson transition_hash)
                    ; ("header", Mina_block.Header.to_yojson header)
                    ] ) )
        | `Disconnected ->
            [%log internal] "Failure"
              ~metadata:[ ("reason", `String "Disconnected") ] ;
            Mina_metrics.(Counter.inc_one Rejected_blocks.worse_than_root) ;
            let protocol_state = Mina_block.Header.protocol_state header in
            [%log error]
              ~metadata:
                [ ("state_hash", State_hash.to_yojson transition_hash)
                ; ("reason", `String "not selected over current root")
                ; ( "protocol_state"
                  , Mina_block.Header.protocol_state header
                    |> Protocol_state.value_to_yojson )
                ]
              "Validation error: external transition with state hash \
               $state_hash was rejected for reason $reason" ;
            let is_in_root_history =
              let open Transition_frontier.Extensions in
              get_extension
                (Transition_frontier.extensions frontier)
                Root_history
              |> Root_history.mem
            in
            let parent_hash =
              Protocol_state.previous_state_hash protocol_state
            in
            let action =
              if
                is_in_root_history transition_hash
                || Option.is_some (Lru.find outdated_root_cache transition_hash)
              then Trust_system.Actions.Sent_old_gossip
              else if
                is_in_root_history parent_hash
                || Option.is_some (Lru.find outdated_root_cache parent_hash)
              then (
                Lru.add outdated_root_cache ~key:transition_hash ~data:() ;
                Sent_useless_gossip )
              else Disconnected_chain
            in
            Trust_system.record_envelope_sender trust_system logger sender
              ( action
              , Some
                  ( "received transition that was not connected to our chain \
                     from $sender"
                  , [ ("sender", Envelope.Sender.to_yojson sender)
                    ; ("header", Mina_block.Header.to_yojson header)
                    ] ) )
        | `Non_empty_staged_ledger_diff_after_stop_slot ->
            [%log error]
              ~metadata:
                [ ("state_hash", State_hash.to_yojson transition_hash)
                ; ( "reason"
                  , `String "not empty staged ledger diff after slot_tx_end" )
                ; ( "block_slot"
                  , Mina_numbers.Global_slot_since_hard_fork.to_yojson
                    @@ Consensus.Data.Consensus_state.curr_global_slot
                    @@ Protocol_state.consensus_state
                    @@ Header.protocol_state header )
                ]
              "Validation error: external transition with state hash \
               $state_hash was rejected for reason $reason" ;
            Deferred.unit
        | `Block_after_after_stop_slot ->
            [%log error]
              ~metadata:
                [ ("state_hash", State_hash.to_yojson transition_hash)
                ; ("reason", `String "block after slot_chain_end")
                ; ( "block_slot"
                  , Mina_numbers.Global_slot_since_hard_fork.to_yojson
                    @@ Consensus.Data.Consensus_state.curr_global_slot
                    @@ Protocol_state.consensus_state
                    @@ Header.protocol_state header )
                ]
              "Validation error: external transition with state hash \
               $state_hash was rejected for reason $reason" ;
            Deferred.unit )

(** Return the function that validates one incoming block or header against
    [frontier], passing it to [on_valid] if it is relevant. *)
let create_handler ~context:(module Context : CONTEXT) ~trust_system
    ~time_controller ~frontier ~on_valid ~block_registry =
  let open Context in
  let handle =
    create_handler_or_raise
      ~context:(module Context)
      ~trust_system ~time_controller ~frontier ~on_valid ~block_registry
  in
  fun ((_, `Valid_cb vc) as transition) ->
    match%map
      Monitor.try_with ~here:[%here] ~extract_exn:true ~rest:`Log (fun () ->
          handle transition )
    with
    | Ok () ->
        ()
    | Error exn ->
        [%log error] "Exception while validating a transition: $exn"
          ~metadata:[ ("exn", Error_json.error_to_yojson (Error.of_exn exn)) ] ;
        Option.iter vc ~f:(fun vc ->
            Mina_net2.Validation_callback.fire_if_not_already_fired vc `Ignore )

let%test_module "Transition_handler.Validator tests" =
  ( module struct
    open Async

    let logger = Logger.null ()

    let precomputed_values = Lazy.force Precomputed_values.for_unit_tests

    let constraint_constants = precomputed_values.constraint_constants

    let time_controller = Block_time.Controller.basic ~logger

    let trust_system = Trust_system.null ()

    let verifier =
      Async.Thread_safe.block_on_async_exn (fun () ->
          Verifier.For_tests.default ~constraint_constants ~logger
            ~proof_level:precomputed_values.proof_level () )

    module Context = struct
      let logger = logger

      let precomputed_values = precomputed_values

      let constraint_constants = constraint_constants

      let consensus_constants = precomputed_values.consensus_constants
    end

    (* A frontier holding just a root, and a chain of breadcrumbs on it. *)
    let gen_frontier_and_chain =
      let branch_size = 1 in
      Transition_frontier.For_tests.gen_with_branch ~precomputed_values
        ~verifier ~max_length:(branch_size + 1) ~frontier_size:1 ~branch_size ()

    (* [breadcrumb]'s block as it arrives from the network. *)
    let incoming_block breadcrumb =
      Transition_frontier.Breadcrumb.validated_transition breadcrumb
      |> Mina_block.Validated.remember
      |> Mina_block.Validation.reset_frontier_dependencies_validation
      |> Mina_block.Validation.reset_staged_ledger_diff_validation
      |> fun data -> Envelope.Incoming.wrap ~data ~sender:Envelope.Sender.Local

    (* Validate [breadcrumb]'s block against [frontier], returning how its
       validation callback resolved and the state hashes of the transitions
       written on as valid. *)
    let validate frontier breadcrumb =
      Thread_safe.block_on_async_exn (fun () ->
          let valid = ref [] in
          let block_registry =
            Block_registry.create ~logger ~cache_exceptions:false
          in
          let handle =
            create_handler
              ~context:(module Context)
              ~trust_system ~time_controller ~frontier
              ~on_valid:(fun x -> valid := x :: !valid)
              ~block_registry
          in
          let vc = Mina_net2.Validation_callback.create_without_expiration () in
          let resolved = ref None in
          Mina_net2.Validation_callback.set_on_resolve vc (fun outcome ->
              resolved := Some outcome ) ;
          let%map () =
            handle (`Block (incoming_block breadcrumb), `Valid_cb (Some vc))
          in
          ( !resolved
          , List.rev_map !valid ~f:(fun b_or_h ->
                match b_or_h with
                | `Block cached ->
                    let block =
                      Cache_lib.Cached.invalidate_with_failure cached
                    in
                    State_hash.With_state_hashes.state_hash
                      (Mina_block.Validation.block_with_hash
                         (Envelope.Incoming.data block) )
                | `Header h ->
                    State_hash.With_state_hashes.state_hash
                      (fst (Envelope.Incoming.data h)) ) ) )

    type resolution = [ `Accept | `Reject | `Ignore | `Expired ] option
    [@@deriving compare, sexp]

    let%test_unit "A block already in the frontier is ignored" =
      Quickcheck.test ~trials:1 gen_frontier_and_chain
        ~f:(fun (frontier, _chain) ->
          let resolved, valid =
            validate frontier (Transition_frontier.root frontier)
          in
          [%test_eq: resolution] resolved (Some `Ignore) ;
          [%test_eq: State_hash.t list] valid [] )

    let%test_unit "A block extending the frontier is passed on unanswered" =
      Quickcheck.test ~trials:1 gen_frontier_and_chain
        ~f:(fun (frontier, chain) ->
          let block = List.hd_exn chain in
          let resolved, valid = validate frontier block in
          [%test_eq: resolution] resolved None ;
          [%test_eq: State_hash.t list] valid
            [ Transition_frontier.Breadcrumb.state_hash block ] )
  end )
