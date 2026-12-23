(* Only show stdout for failed inline tests. *)
open Core
open Async
open Mina_base
open Mina_state
open Pipe_lib.Strict_pipe
open Network_peer
open Mina_stdlib
module Ledger = Mina_ledger.Ledger
module Root_ledger = Mina_ledger.Root
module Sync_ledger = Mina_ledger.Sync_ledger
module Transition_cache = Transition_cache

module type CONTEXT = sig
  val logger : Logger.t

  val precomputed_values : Precomputed_values.t

  val constraint_constants : Genesis_constants.Constraint_constants.t

  val consensus_constants : Consensus.Constants.t

  val ledger_sync_config : Syncable_ledger.daemon_config

  val proof_cache_db : Proof_cache_tag.cache_db

  val signature_kind : Mina_signature_kind.t
end

type Structured_log_events.t += Bootstrap_complete
  [@@deriving register_event { msg = "Bootstrap state: complete." }]

type t =
  { context : (module CONTEXT)
  ; trust_system : Trust_system.t
  ; verifier : Verifier.t
  ; mutable best_seen_transition : Mina_block.initial_valid_block
  ; mutable current_root : Mina_block.initial_valid_block
  ; network : Mina_networking.t
  ; mutable num_of_root_snarked_ledger_retargeted : int
  }

(** An auxiliary data structure for collecting various metrics for bootstrap controller. *)
type bootstrap_cycle_stats =
  { cycle_result : string
  ; sync_ledger_time : Time.Span.t
  ; staged_ledger_data_download_time : Time.Span.t
  ; staged_ledger_construction_time : Time.Span.t option
  ; local_state_sync_required : bool
  ; local_state_sync_time : Time.Span.t option
  }
[@@deriving to_yojson]

let time_deferred deferred =
  let start_time = Time.now () in
  let%map result = deferred in
  let end_time = Time.now () in
  (Time.diff end_time start_time, result)

let worth_getting_root ({ context = (module Context); _ } as t) candidate =
  let module Consensus_context = struct
    include Context

    let logger =
      Logger.extend logger
        [ ( "selection_context"
          , `String "Bootstrap_controller.worth_getting_root" )
        ]
  end in
  Consensus.Hooks.equal_select_status `Take
  @@ Consensus.Hooks.select
       ~context:(module Consensus_context)
       ~existing:
         ( t.best_seen_transition |> Mina_block.Validation.block_with_hash
         |> With_hash.map ~f:Mina_block.consensus_state )
       ~candidate

let received_bad_proof ({ context = (module Context); _ } as t) host e =
  let open Context in
  Trust_system.(
    record t.trust_system logger host
      Actions.
        ( Violated_protocol
        , Some
            ( "Bad ancestor proof: $error"
            , [ ("error", Error_json.error_to_yojson e) ] ) ))

let done_syncing_root root_sync_ledger =
  Option.is_some (Sync_ledger.Root.peek_valid_tree root_sync_ledger)

let should_sync ~root_sync_ledger t candidate_state =
  (not @@ done_syncing_root root_sync_ledger)
  && worth_getting_root t candidate_state

(** Update [Synced_ledger]'s target and [best_seen_transition] and [current_root] accordingly. *)
let start_sync_job_with_peer ~sender ~root_sync_ledger
    ({ context = (module Context); _ } as t) peer_best_tip peer_root =
  let open Context in
  let%bind () =
    Trust_system.(
      record t.trust_system logger sender
        Actions.
          ( Fulfilled_request
          , Some ("Received verified peer root and best tip", []) ))
  in
  t.best_seen_transition <- peer_best_tip ;
  t.current_root <- peer_root ;
  let blockchain_state =
    t.current_root |> Mina_block.Validation.block |> Mina_block.header
    |> Mina_block.Header.protocol_state |> Protocol_state.blockchain_state
  in
  let expected_staged_ledger_hash =
    blockchain_state |> Blockchain_state.staged_ledger_hash
  in
  let snarked_ledger_hash =
    blockchain_state |> Blockchain_state.snarked_ledger_hash
  in
  return
  @@
  match
    Sync_ledger.Root.new_goal root_sync_ledger
      (Frozen_ledger_hash.to_ledger_hash snarked_ledger_hash)
      ~data:
        ( State_hash.With_state_hashes.state_hash
          @@ Mina_block.Validation.block_with_hash t.current_root
        , sender
        , expected_staged_ledger_hash )
      ~equal:(fun (hash1, _, _) (hash2, _, _) -> State_hash.equal hash1 hash2)
  with
  | `New ->
      t.num_of_root_snarked_ledger_retargeted <-
        t.num_of_root_snarked_ledger_retargeted + 1 ;
      `Syncing_new_snarked_ledger
  | `Update_data ->
      `Updating_root_transition
  | `Repeat ->
      `Ignored

let to_consensus_state h =
  Mina_block.Header.protocol_state h |> Protocol_state.consensus_state

(** For each transition, this function would compare it with the existing one.
    If the incoming transition is better, then download the merkle list from
    that transition to its root and verify it. If we get a better root than
    the existing one, then reset the Sync_ledger's target by calling
    [start_sync_job_with_peer] function. *)
let on_transition ({ context = (module Context); _ } as t) ~sender
    ~root_sync_ledger candidate_header =
  let open Context in
  let candidate_consensus_state =
    With_hash.map ~f:to_consensus_state candidate_header
  in
  if not @@ should_sync ~root_sync_ledger t candidate_consensus_state then
    Deferred.return `Ignored
  else
    match%bind
      Mina_networking.get_ancestry t.network sender.Peer.peer_id
        (With_hash.map_hash candidate_consensus_state
           ~f:State_hash.State_hashes.state_hash )
    with
    | Error e ->
        [%log error]
          ~metadata:[ ("error", Error_json.error_to_yojson e) ]
          !"Could not get the proof of the root transition from the network: \
            $error" ;
        Deferred.return `Ignored
    | Ok peer_root_with_proof -> (
        let pcd =
          peer_root_with_proof.data
          |> Proof_carrying_data.map
               ~f:
                 (Mina_block.write_all_proofs_to_disk ~signature_kind
                    ~proof_cache_db )
          |> Proof_carrying_data.map_proof
               ~f:
                 (Tuple2.map_snd
                    ~f:
                      (Mina_block.write_all_proofs_to_disk ~signature_kind
                         ~proof_cache_db ) )
        in
        match%bind
          Mina_block.verify_on_header
            ~verify:
              (Sync_handler.Root.verify
                 ~context:(module Context)
                 ~verifier:t.verifier candidate_consensus_state )
            pcd
        with
        | Ok (`Root root, `Best_tip best_tip) ->
            if done_syncing_root root_sync_ledger then return `Ignored
            else
              start_sync_job_with_peer ~sender ~root_sync_ledger t best_tip root
        | Error e ->
            return (received_bad_proof t sender e |> Fn.const `Ignored) )

(** A helper function that wraps the calls to Sync_ledger and iterate through
    incoming transitions, add those to the transition_cache and calls
    [on_transition] function. *)
let sync_ledger ({ context = (module Context); _ } as t) ~preferred
    ~root_sync_ledger ~transition_graph ~sync_ledger_reader =
  let open Context in
  let query_reader = Sync_ledger.Root.query_reader root_sync_ledger in
  let response_writer = Sync_ledger.Root.answer_writer root_sync_ledger in
  Mina_networking.glue_sync_ledger ~preferred t.network
    ~target:(Sync_ledger.Root.target root_sync_ledger)
    query_reader response_writer ;
  Pipe_lib.Choosable_synchronous_pipe.iter sync_ledger_reader
    ~f:(fun (b_or_h, `Valid_cb vc) ->
      let header_with_hash, sender, transition_cache_element =
        match b_or_h with
        | `Block b_env ->
            ( Envelope.Incoming.data b_env
              |> Mina_block.Validation.block_with_hash
              |> With_hash.map ~f:Mina_block.header
            , Envelope.Incoming.remote_sender_exn b_env
            , Envelope.Incoming.map ~f:(fun x -> `Block x) b_env )
        | `Header h_env ->
            ( Envelope.Incoming.data h_env
              |> Mina_block.Validation.header_with_hash
            , Envelope.Incoming.remote_sender_exn h_env
            , Envelope.Incoming.map ~f:(fun x -> `Header x) h_env )
      in
      let previous_state_hash =
        With_hash.data header_with_hash
        |> Mina_block.Header.protocol_state
        |> Protocol_state.previous_state_hash
      in
      Transition_cache.add transition_graph ~parent:previous_state_hash
        (transition_cache_element, vc) ;
      (* TODO: Efficiently limiting the number of green threads in #1337 *)
      if
        worth_getting_root t
          (With_hash.map ~f:to_consensus_state header_with_hash)
      then (
        [%log trace] "Added the transition from sync_ledger_reader into cache"
          ~metadata:
            [ ( "state_hash"
              , State_hash.to_yojson
                  (State_hash.With_state_hashes.state_hash header_with_hash) )
            ; ( "header"
              , Mina_block.Header.to_yojson (With_hash.data header_with_hash) )
            ] ;

        Deferred.ignore_m
        @@ on_transition t ~sender ~root_sync_ledger header_with_hash )
      else Deferred.unit )

let external_transition_compare ~context:(module Context : CONTEXT) =
  let get_consensus_state =
    Fn.compose Protocol_state.consensus_state Mina_block.Header.protocol_state
  in
  Comparable.lift
    (fun existing candidate ->
      (* To prevent the logger to spam a lot of messages, the logger input is set to null *)
      if
        State_hash.equal
          (State_hash.With_state_hashes.state_hash existing)
          (State_hash.With_state_hashes.state_hash candidate)
      then 0
      else if
        Consensus.Hooks.equal_select_status `Keep
        @@ Consensus.Hooks.select ~context:(module Context) ~existing ~candidate
      then -1
      else 1 )
    ~f:(With_hash.map ~f:get_consensus_state)

let download_snarked_ledger ~trust_system ~preferred_peers ~transition_graph
    ~sync_ledger_reader ~context ~bootstrap_status t temp_snarked_ledger =
  time_deferred
    (let root_sync_ledger =
       Sync_ledger.Root.create temp_snarked_ledger ~context ~trust_system
     in
     don't_wait_for
       (sync_ledger t ~preferred:preferred_peers ~root_sync_ledger
          ~transition_graph ~sync_ledger_reader ) ;
     (* We ignore the resulting ledger returned here since it will always
        * be the same as the ledger we started with because we are syncing
        * a db ledger. *)
     let%map _, data =
       Bootstrap_status.with_ledger_sync bootstrap_status Root_snarked
         ~target:(fun () ->
           Pipe_lib.Broadcast_pipe.Reader.peek
             (Sync_ledger.Root.target root_sync_ledger) )
         ~progress:(fun () -> Sync_ledger.Root.progress root_sync_ledger)
         ~f:(fun () -> Sync_ledger.Root.valid_tree root_sync_ledger)
     in
     Sync_ledger.Root.destroy root_sync_ledger ;
     data )

let handle_scan_state_and_aux ~logger ~expected_staged_ledger_hash
    ~temp_snarked_ledger ~verifier ~constraint_constants ~signature_kind
    ~proof_cache_db t
    (scan_state, received_merkle_root, pending_coinbases, protocol_states) =
  if
    not
      (Ledger_hash.equal received_merkle_root
         (Staged_ledger_hash.ledger_hash expected_staged_ledger_hash) )
  then
    return (None, Or_error.error_string "received faulty merkle root from peer")
  else
    O1trace.thread "construct_root_staged_ledger" (fun () ->
        let protocol_states =
          List.map protocol_states
            ~f:(With_hash.of_data ~hash_data:Protocol_state.hashes)
        in
        (* step 3. Construct staged ledger from snarked ledger, scan state
           and pending coinbases. *)
        (* Construct the staged ledger before constructing the transition
         * frontier in order to verify the scan state we received.
         * TODO: reorganize the code to avoid doing this twice (#3480) *)
        let temp_mask = Root_ledger.as_masked temp_snarked_ledger in
        (* [of_stable] is called here to verify the scan state we received. We
         * ignore the resulting staged ledger's ledger (from [temp_mask]). Later
         * we call [Transition_frontier.load] which will indirectly invoke
         * [of_stable] again, repeating the same computation (except for the
         * checks on untrusted data, which are skipped). Chain of calls:
         * [Transition_frontier.load] -> .. -> [load_from_persistence_and_start]
         * -> [load_full_frontier] -> [construct_staged_ledger_at_root] ->
         * -> [of_stable]
         *)
        let%map staged_ledger_construction_time, staged_ledger =
          time_deferred
            (Staged_ledger.of_stable ~logger ~constraint_constants
               ~signature_kind ~proof_cache_db ~check:(`Untrusted verifier)
               ~snarked_ledger:temp_mask
               ~expected_hash:expected_staged_ledger_hash ~protocol_states
               ~pending_coinbases scan_state )
        in
        let result =
          let open Or_error.Let_syntax in
          let%bind staged_ledger = staged_ledger in
          let%map new_root =
            t.current_root
            |> Mina_block.Validation.skip_frontier_dependencies_validation
                 `This_block_belongs_to_a_detached_subtree
            |> Mina_block.Validation.validate_staged_ledger_hash
                 (`Staged_ledger_already_materialized
                   (Staged_ledger.hash staged_ledger) )
            |> Result.map_error ~f:(fun _ ->
                   Error.of_string "received faulty scan state from peer" )
          in
          ( Staged_ledger.scan_state staged_ledger
          , pending_coinbases
          , new_root
          , protocol_states )
        in
        ignore
          ( Ledger.Maskable.unregister_mask_exn ~loc:__LOC__ temp_mask
            : Ledger.unattached_mask ) ;
        (Some staged_ledger_construction_time, result) )

(** Run one bootstrap cycle *)
let run_cycle ~context:(module Context : CONTEXT) ~trust_system ~verifier
    ~network ~consensus_local_state ~network_transition_pipe ~preferred_peers
    ~persistent_root ~persistent_frontier ~initial_root_transition
    ~bootstrap_status ~transition_graph previous_cycles =
  let open Context in
  Bootstrap_status.start_bootstrap_attempt bootstrap_status ;
  (* The short-lived pipe allocated here will be closed
     when a follow-up pipe is allocated: in the next cycle of bootstrap
     or when controll is passed to the transition frontier controller.staged_ledger_construction_time
     Because [Choosable_synchronous_pipe.t] is used, no data will be lost: any
     successful read is followed by mom-blocking handling, and if the read/write
     pair is not consumed, it will continue in a follow-up pipe allocated in the
     next call to [Swappable.swap_reader].
  *)
  let%bind sync_ledger_reader = Swappable.swap_reader network_transition_pipe in
  let initial_root_transition =
    initial_root_transition |> Mina_block.Validated.remember
    |> Mina_block.Validation.reset_frontier_dependencies_validation
    |> Mina_block.Validation.reset_staged_ledger_diff_validation
  in
  let t =
    { network
    ; context = (module Context)
    ; trust_system
    ; verifier
    ; best_seen_transition = initial_root_transition
    ; current_root = initial_root_transition
    ; num_of_root_snarked_ledger_retargeted = 0
    }
  in
  let temp_persistent_root_instance =
    Transition_frontier.Persistent_root.create_instance_exn persistent_root
  in
  let temp_snarked_ledger =
    Transition_frontier.Persistent_root.Instance.snarked_ledger
      temp_persistent_root_instance
  in
  (* step 1. download snarked_ledger *)
  Bootstrap_status.set_phase bootstrap_status Syncing_root_ledger ;
  let%bind sync_ledger_time, (hash, sender, expected_staged_ledger_hash) =
    download_snarked_ledger
      ~context:(module Context)
      ~trust_system ~preferred_peers ~transition_graph ~sync_ledger_reader
      ~bootstrap_status t temp_snarked_ledger
  in
  Mina_metrics.(
    Counter.inc Bootstrap.root_snarked_ledger_sync_ms
      Time.Span.(to_ms sync_ledger_time)) ;
  Mina_metrics.(
    Gauge.set Bootstrap.num_of_root_snarked_ledger_retargeted
      (Float.of_int t.num_of_root_snarked_ledger_retargeted)) ;
  (* step 2. Download scan state and pending coinbases. *)
  Bootstrap_status.set_phase bootstrap_status Downloading_scan_state ;
  let%bind ( staged_ledger_data_download_time
           , (staged_ledger_construction_time, staged_ledger_aux_result) ) =
    let%bind ( staged_ledger_data_download_time
             , staged_ledger_data_download_result ) =
      time_deferred
        (Mina_networking.get_staged_ledger_aux_and_pending_coinbases_at_hash
           t.network sender.peer_id hash )
    in
    match staged_ledger_data_download_result with
    | Error err ->
        Deferred.return (staged_ledger_data_download_time, (None, Error err))
    | Ok result ->
        Bootstrap_status.set_phase bootstrap_status Building_staged_ledger ;
        let%map res =
          match%map
            Monitor.try_with ~here:[%here] ~extract_exn:true ~rest:`Log
              (fun () ->
                handle_scan_state_and_aux ~logger ~expected_staged_ledger_hash
                  ~temp_snarked_ledger ~verifier ~constraint_constants
                  ~signature_kind ~proof_cache_db t result )
          with
          | Ok res ->
              res
          | Error exn ->
              (None, Error (Error.tag ~tag:"exn" (Error.of_exn exn)))
        in
        (staged_ledger_data_download_time, res)
  in
  Transition_frontier.Persistent_root.Instance.close
    temp_persistent_root_instance ;
  match staged_ledger_aux_result with
  | Error e ->
      let%map () =
        Trust_system.(
          record t.trust_system logger sender
            Actions.
              ( Outgoing_connection_error
              , Some
                  ( "Can't find scan state from the peer or received faulty \
                     scan state from the peer."
                  , [] ) ))
      in
      [%log error]
        ~metadata:
          [ ("error", Error_json.error_to_yojson e)
          ; ("state_hash", State_hash.to_yojson hash)
          ; ( "expected_staged_ledger_hash"
            , Staged_ledger_hash.to_yojson expected_staged_ledger_hash )
          ]
        "Failed to find scan state for the transition with hash $state_hash \
         from the peer or received faulty scan state: $error. Retry bootstrap" ;
      let this_cycle =
        { cycle_result = "failed to download and construct scan state"
        ; sync_ledger_time
        ; staged_ledger_data_download_time
        ; staged_ledger_construction_time
        ; local_state_sync_required = false
        ; local_state_sync_time = None
        }
      in
      Bootstrap_status.fail_bootstrap_attempt bootstrap_status
        ~reason:this_cycle.cycle_result ;
      `Repeat (this_cycle :: previous_cycles)
  | Ok (scan_state, pending_coinbase, new_root, protocol_states) -> (
      let%bind () =
        Trust_system.(
          record t.trust_system logger sender
            Actions.
              ( Fulfilled_request
              , Some ("Received valid scan state from peer", []) ))
      in
      let best_seen_block_with_hash, _ = t.best_seen_transition in
      let consensus_state =
        With_hash.data best_seen_block_with_hash
        |> Mina_block.header |> Mina_block.Header.protocol_state
        |> Protocol_state.consensus_state
      in
      (* step 4. Synchronize consensus local state if necessary *)
      let%bind ( local_state_sync_time
               , (local_state_sync_required, local_state_sync_result) ) =
        time_deferred
          ( match
              Consensus.Hooks.required_local_state_sync
                ~constants:precomputed_values.consensus_constants
                ~consensus_state ~local_state:consensus_local_state
            with
          | None ->
              [%log debug]
                ~metadata:
                  [ ( "local_state"
                    , Consensus.Data.Local_state.to_yojson consensus_local_state
                    )
                  ; ( "consensus_state"
                    , Consensus.Data.Consensus_state.Value.to_yojson
                        consensus_state )
                  ]
                "Not synchronizing consensus local state" ;
              Deferred.return (false, Or_error.return ())
          | Some sync_jobs ->
              [%log info] "Synchronizing consensus local state" ;
              Bootstrap_status.set_phase bootstrap_status Syncing_epoch_ledgers ;
              let%map result =
                Consensus.Hooks.sync_local_state
                  ~context:(module Context)
                  ~local_state:consensus_local_state ~trust_system
                  ~glue_sync_ledger:(Mina_networking.glue_sync_ledger t.network)
                  ~bootstrap_status sync_jobs
              in
              (true, result) )
      in
      match local_state_sync_result with
      | Error e ->
          [%log error]
            ~metadata:[ ("error", Error_json.error_to_yojson e) ]
            "Local state sync failed: $error. Retry bootstrap" ;
          let this_cycle =
            { cycle_result = "failed to synchronize local state"
            ; sync_ledger_time
            ; staged_ledger_data_download_time
            ; staged_ledger_construction_time
            ; local_state_sync_required
            ; local_state_sync_time = Some local_state_sync_time
            }
          in
          Bootstrap_status.fail_bootstrap_attempt bootstrap_status
            ~reason:this_cycle.cycle_result ;
          Deferred.return (`Repeat (this_cycle :: previous_cycles))
      | Ok () ->
          (* step 5. Close the old frontier and reload a new one from disk. *)
          Bootstrap_status.set_phase bootstrap_status Loading_frontier ;
          let new_root_data : Transition_frontier.Root_data.Limited.t =
            Transition_frontier.Root_data.Limited.create
              ~transition:(Mina_block.Validated.lift new_root)
              ~scan_state ~pending_coinbase ~protocol_states
          in
          let%bind () =
            Transition_frontier.Persistent_frontier.reset_database_exn
              persistent_frontier ~root_data:new_root_data
              ~genesis_state_hash:
                (State_hash.With_state_hashes.state_hash
                   precomputed_values.protocol_state_with_hashes )
          in
          (* TODO: lazy load db in persistent root to avoid unnecessary opens like this *)
          Transition_frontier.Persistent_root.(
            set_root_state_hash persistent_root
            @@ Mina_block.Validated.state_hash
            @@ Mina_block.Validated.lift new_root) ;
          let%bind new_frontier =
            let fail msg =
              failwith
                ( "failed to initialize transition frontier after \
                   bootstrapping: " ^ msg )
            in
            Transition_frontier.load
              ~context:(module Context)
              ~retry_with_fresh_db:false ~verifier ~consensus_local_state
              ~persistent_root ~persistent_frontier ()
            >>| function
            | Ok frontier ->
                frontier
            | Error (`Failure msg) ->
                fail msg
            | Error `Bootstrap_required ->
                fail
                  "bootstrap still required (indicates logical error in code)"
            | Error `Persistent_frontier_malformed ->
                fail "persistent frontier was malformed"
            | Error `Snarked_ledger_mismatch ->
                fail
                  "this should not happen, because we just reset the \
                   snarked_ledger"
          in
          (* Blocks that arrive from here on wait in the network pipe for the
             frontier controller, instead of being collected too late to be
             passed on. *)
          let%map (_ : _ Pipe_lib.Choosable_synchronous_pipe.reader_t) =
            Swappable.swap_reader network_transition_pipe
          in
          [%str_log info] Bootstrap_complete ;
          let collected_transitions = Transition_cache.data transition_graph in
          let logger =
            Logger.extend logger
              [ ("context", `String "Filter collected transitions in bootstrap")
              ]
          in
          let root_consensus_state =
            Transition_frontier.(
              Breadcrumb.consensus_state_with_hashes (root new_frontier))
          in
          let filtered_collected_transitions =
            List.filter collected_transitions
              ~f:(fun (incoming_transition, _) ->
                let transition =
                  Envelope.Incoming.data incoming_transition
                  |> Transition_cache.header_with_hash
                in
                Consensus.Hooks.equal_select_status `Take
                @@ Consensus.Hooks.select
                     ~context:(module Context)
                     ~existing:root_consensus_state
                     ~candidate:
                       (With_hash.map
                          ~f:
                            (Fn.compose Protocol_state.consensus_state
                               Mina_block.Header.protocol_state )
                          transition ) )
          in
          [%log debug] "Sorting filtered transitions by consensus state"
            ~metadata:[] ;
          let sorted_filtered_collected_transitions =
            O1trace.sync_thread "sorting_collected_transitions" (fun () ->
                List.sort filtered_collected_transitions
                  ~compare:
                    (Comparable.lift
                       ~f:(fun (x, _) ->
                         Transition_cache.header_with_hash
                         @@ Envelope.Incoming.data x )
                       (external_transition_compare ~context:(module Context)) ) )
          in
          let this_cycle =
            { cycle_result = "success"
            ; sync_ledger_time
            ; staged_ledger_data_download_time
            ; staged_ledger_construction_time
            ; local_state_sync_required
            ; local_state_sync_time = Some local_state_sync_time
            }
          in
          `Finished
            ( this_cycle :: previous_cycles
            , (new_frontier, sorted_filtered_collected_transitions) ) )

(** The entry point function for bootstrap controller. When bootstrap finished
    it would return a transition frontier with the root breadcrumb and a list
    of transitions collected during bootstrap.

    Bootstrap controller would do the following steps to contrust the
    transition frontier:
    1. Download the root snarked_ledger.
    2. Download the scan state and pending coinbases.
    3. Construct the staged ledger from the snarked ledger, scan state and
       pending coinbases.
    4. Synchronize the consensus local state if necessary.
    5. Close the old frontier and reload a new one from disk.
 *)
let run ~context:(module Context : CONTEXT) ~trust_system ~verifier ~network
    ~consensus_local_state ~network_transition_pipe ~preferred_peers
    ~persistent_root ~persistent_frontier ~initial_root_transition
    ~bootstrap_status =
  let open Context in
  let run_cycle =
    run_cycle
      ~context:(module Context : CONTEXT)
      ~trust_system ~verifier ~network ~consensus_local_state
      ~network_transition_pipe ~preferred_peers ~persistent_root
      ~persistent_frontier ~initial_root_transition ~bootstrap_status
      ~transition_graph:(Transition_cache.create ())
  in
  O1trace.thread "bootstrap"
  @@ fun () ->
  let%map time_elapsed, (cycles, result) =
    time_deferred @@ Deferred.repeat_until_finished [] run_cycle
  in
  [%log info] "Bootstrap completed in $time_elapsed: $bootstrap_stats"
    ~metadata:
      [ ("time_elapsed", Time.Span.to_yojson_hum time_elapsed)
      ; ( "bootstrap_stats"
        , `List (List.map ~f:bootstrap_cycle_stats_to_yojson cycles) )
      ] ;
  Mina_metrics.(
    Gauge.set Bootstrap.bootstrap_time_ms Core.Time.(Span.to_ms @@ time_elapsed)) ;
  result

let%test_module "Bootstrap_controller tests" =
  ( module struct
    let max_frontier_length =
      Transition_frontier.global_max_length Genesis_constants.For_unit_tests.t

    let logger = Logger.null ()

    let () =
      (* Disable log messages from best_tip_diff logger. *)
      Logger.Consumer_registry.register ~commit_id:""
        ~id:Logger.Logger_id.best_tip_diff ~processor:(Logger.Processor.raw ())
        ~transport:
          (Logger.Transport.create
             ( module struct
               type t = unit

               let transport () _ = ()
             end )
             () )
        ()

    let trust_system =
      let s = Trust_system.null () in
      don't_wait_for
        (Pipe_lib.Strict_pipe.Reader.iter
           (Trust_system.upcall_pipe s)
           ~f:(const Deferred.unit) ) ;
      s

    let precomputed_values = Lazy.force Precomputed_values.for_unit_tests

    let proof_level = precomputed_values.proof_level

    let constraint_constants = precomputed_values.constraint_constants

    let ledger_sync_config =
      Syncable_ledger.create_config
        ~compile_config:Mina_compile_config.For_unit_tests.t
        ~max_subtree_depth:None ~default_subtree_depth:None ()

    module Context = struct
      let logger = logger

      let precomputed_values = precomputed_values

      let constraint_constants =
        Genesis_constants.For_unit_tests.Constraint_constants.t

      let consensus_constants = precomputed_values.consensus_constants

      let ledger_sync_config =
        Syncable_ledger.create_config
          ~compile_config:Mina_compile_config.For_unit_tests.t
          ~max_subtree_depth:None ~default_subtree_depth:None ()

      let proof_cache_db = Proof_cache_tag.For_tests.create_db ()

      let signature_kind = Mina_signature_kind.Testnet
    end

    let verifier =
      Async.Thread_safe.block_on_async_exn (fun () ->
          Verifier.For_tests.default ~constraint_constants ~logger ~proof_level
            () )

    module Genesis_ledger = (val precomputed_values.genesis_ledger)

    let downcast_transition ~sender transition =
      let transition =
        transition |> Mina_block.Validated.remember
        |> Mina_block.Validation.reset_frontier_dependencies_validation
        |> Mina_block.Validation.reset_staged_ledger_diff_validation
      in
      Envelope.Incoming.wrap ~data:transition
        ~sender:(Envelope.Sender.Remote sender)

    let downcast_breadcrumb ~sender breadcrumb =
      downcast_transition ~sender
        (Transition_frontier.Breadcrumb.validated_transition breadcrumb)

    let make_non_running_bootstrap ~genesis_root ~network =
      let transition =
        genesis_root
        |> Mina_block.Validation.reset_frontier_dependencies_validation
        |> Mina_block.Validation.reset_staged_ledger_diff_validation
      in
      { context = (module Context)
      ; trust_system
      ; verifier
      ; best_seen_transition = transition
      ; current_root = transition
      ; network
      ; num_of_root_snarked_ledger_retargeted = 0
      }

    let%test_unit "Bootstrap controller caches all transitions it is passed \
                   through the transition_reader" =
      let branch_size = (max_frontier_length * 2) + 2 in
      Quickcheck.test ~trials:1
        (let open Quickcheck.Generator.Let_syntax in
        (* we only need one node for this test, but we need more than one peer so that mina_networking does not throw an error *)
        let%bind fake_network =
          Fake_network.Generator.(
            gen ~precomputed_values ~verifier ~max_frontier_length
              ~ledger_sync_config [ fresh_peer; fresh_peer ])
        in
        let%map make_branch =
          Transition_frontier.Breadcrumb.For_tests.gen_seq ~precomputed_values
            ~verifier
            ~accounts_with_secret_keys:(Lazy.force Genesis_ledger.accounts)
            branch_size
        in
        let [ me; _ ] = fake_network.peer_networks in
        let branch =
          Async.Thread_safe.block_on_async_exn (fun () ->
              make_branch (Transition_frontier.root me.state.frontier) )
        in
        (fake_network, branch))
        ~f:(fun (fake_network, branch) ->
          let [ me; other ] = fake_network.peer_networks in
          let genesis_root =
            Transition_frontier.(
              Breadcrumb.validated_transition @@ root me.state.frontier)
            |> Mina_block.Validated.remember
          in
          let transition_graph = Transition_cache.create () in
          let sync_ledger_reader, sync_ledger_writer =
            Pipe_lib.Choosable_synchronous_pipe.create ()
          in
          let bootstrap =
            make_non_running_bootstrap ~genesis_root ~network:me.network
          in
          let root_sync_ledger =
            Sync_ledger.Root.create
              (Transition_frontier.root_snarked_ledger me.state.frontier)
              ~context:(module Context)
              ~trust_system
          in
          Async.Thread_safe.block_on_async_exn (fun () ->
              let sync_deferred =
                sync_ledger bootstrap ~root_sync_ledger ~transition_graph
                  ~preferred:[] ~sync_ledger_reader
              in
              let%bind sync_ledger_writer' =
                Deferred.List.fold ~init:sync_ledger_writer branch
                  ~f:(fun sync_ledger_writer breadcrumb ->
                    Pipe_lib.Choosable_synchronous_pipe.write sync_ledger_writer
                      ( `Block
                          (downcast_breadcrumb ~sender:other.peer breadcrumb)
                      , `Valid_cb None ) )
              in
              Pipe_lib.Choosable_synchronous_pipe.close sync_ledger_writer' ;
              sync_deferred ) ;
          let expected_transitions =
            List.map branch
              ~f:
                (Fn.compose
                   (With_hash.map ~f:Mina_block.header)
                   (Fn.compose Mina_block.Validation.block_with_hash
                      (Fn.compose Mina_block.Validated.remember
                         Transition_frontier.Breadcrumb.validated_transition ) ) )
          in
          let saved_transitions =
            Transition_cache.data transition_graph
            |> List.map ~f:(fun (x, _) ->
                   Transition_cache.header_with_hash @@ Envelope.Incoming.data x )
          in
          let module E = struct
            module T = struct
              type t = Mina_block.Header.t State_hash.With_state_hashes.t
              [@@deriving sexp]

              let compare = external_transition_compare ~context:(module Context)
            end

            include Comparable.Make (T)
          end in
          [%test_result: E.Set.t]
            (E.Set.of_list saved_transitions)
            ~expect:(E.Set.of_list expected_transitions) )

    let run_bootstrap ?(bootstrap_status = Bootstrap_status.create ())
        ~timeout_duration ~my_net ~network_transition_pipe () =
      let open Fake_network in
      let time_controller = Block_time.Controller.basic ~logger in
      let persistent_root =
        Transition_frontier.persistent_root my_net.state.frontier
      in
      let persistent_frontier =
        Transition_frontier.persistent_frontier my_net.state.frontier
      in
      let initial_root_transition =
        Transition_frontier.(
          Breadcrumb.validated_transition (root my_net.state.frontier))
      in
      let%bind () =
        Transition_frontier.close ~loc:__LOC__ my_net.state.frontier
      in
      [%log info] "bootstrap begin" ;
      Block_time.Timeout.await_exn time_controller ~timeout_duration
        (run
           ~context:(module Context)
           ~trust_system ~verifier ~network:my_net.network ~preferred_peers:[]
           ~consensus_local_state:my_net.state.consensus_local_state
           ~network_transition_pipe ~persistent_root ~persistent_frontier
           ~initial_root_transition ~bootstrap_status )

    let assert_transitions_increasingly_sorted ~root
        (incoming_transitions : Transition_cache.element list) =
      let root =
        Transition_frontier.Breadcrumb.block root |> Mina_block.header
      in
      ignore
        ( List.fold_result ~init:root incoming_transitions
            ~f:(fun max_acc incoming_transition ->
              let With_hash.{ data = header; _ } =
                Transition_cache.header_with_hash
                  (Envelope.Incoming.data @@ fst incoming_transition)
              in
              let header_len h =
                Mina_block.Header.protocol_state h
                |> Protocol_state.consensus_state
                |> Consensus.Data.Consensus_state.blockchain_length
              in
              let open Result.Let_syntax in
              let%map () =
                Result.ok_if_true
                  Mina_numbers.Length.(header_len max_acc <= header_len header)
                  ~error:
                    (Error.of_string
                       "The blocks are not sorted in increasing order" )
              in
              header )
          |> Or_error.ok_exn
          : Mina_block.Header.t )

    let%test_unit "sync with one node after receiving a transition" =
      Quickcheck.test ~trials:1
        Fake_network.Generator.(
          gen ~precomputed_values ~verifier ~max_frontier_length
            ~ledger_sync_config
            [ fresh_peer
            ; peer_with_branch
                ~frontier_branch_size:((max_frontier_length * 2) + 2)
            ])
        ~f:(fun fake_network ->
          let [ my_net; peer_net ] = fake_network.peer_networks in
          let block =
            Envelope.Incoming.wrap
              ~data:
                ( Transition_frontier.best_tip peer_net.state.frontier
                |> Transition_frontier.Breadcrumb.validated_transition
                |> Mina_block.Validated.remember
                |> Mina_block.Validation.reset_frontier_dependencies_validation
                |> Mina_block.Validation.reset_staged_ledger_diff_validation )
              ~sender:(Envelope.Sender.Remote peer_net.peer)
          in
          let network_transition_pipe =
            Swappable.create ~name:(__MODULE__ ^ __LOC__)
              (Buffered (`Capacity 10, `Overflow (Drop_head ignore)))
          in
          Swappable.write network_transition_pipe (`Block block, `Valid_cb None) ;
          let bootstrap_status = Bootstrap_status.create () in
          let new_frontier, sorted_external_transitions =
            Async.Thread_safe.block_on_async_exn (fun () ->
                run_bootstrap ~bootstrap_status
                  ~timeout_duration:(Block_time.Span.of_ms 30_000L)
                  ~my_net ~network_transition_pipe () )
          in
          assert_transitions_increasingly_sorted
            ~root:(Transition_frontier.root new_frontier)
            sorted_external_transitions ;
          [%test_result: Ledger_hash.t]
            ( Root_ledger.merkle_root
            @@ Transition_frontier.root_snarked_ledger new_frontier )
            ~expect:
              ( Root_ledger.merkle_root
              @@ Transition_frontier.root_snarked_ledger peer_net.state.frontier
              ) ;
          let { Bootstrap_status.Snapshot.phase
              ; bootstrap_attempts
              ; ledger_syncs
              ; _
              } =
            Bootstrap_status.snapshot bootstrap_status
          in
          assert (Bootstrap_status.Phase.equal phase Loading_frontier) ;
          assert (bootstrap_attempts >= 1) ;
          match ledger_syncs with
          | [ { ledger = Root_snarked; target; active; progress } ] ->
              assert (not active) ;
              assert progress.synced ;
              [%test_result: Ledger_hash.t option] target
                ~expect:
                  (Some
                     ( Root_ledger.merkle_root
                     @@ Transition_frontier.root_snarked_ledger new_frontier )
                  )
          | _ ->
              failwith "expected only the root snarked ledger's sync" )

    (* [breadcrumb]'s block as it arrives from [peer_net]. *)
    let incoming_block ~(peer_net : Fake_network.peer_network) breadcrumb =
      Envelope.Incoming.wrap
        ~data:
          ( breadcrumb |> Transition_frontier.Breadcrumb.validated_transition
          |> Mina_block.Validated.remember
          |> Mina_block.Validation.reset_frontier_dependencies_validation
          |> Mina_block.Validation.reset_staged_ledger_diff_validation )
        ~sender:(Envelope.Sender.Remote peer_net.peer)

    let collected_state_hash ((incoming, _) : Transition_cache.element) =
      Envelope.Incoming.data incoming
      |> Transition_cache.header_with_hash
      |> State_hash.With_state_hashes.state_hash

    let%test_unit "A block that arrives after bootstrap finishes reaches the \
                   frontier controller" =
      Quickcheck.test ~trials:1
        Fake_network.Generator.(
          gen ~precomputed_values ~verifier ~max_frontier_length
            ~ledger_sync_config
            [ fresh_peer
            ; peer_with_branch
                ~frontier_branch_size:((max_frontier_length * 2) + 2)
            ])
        ~f:(fun fake_network ->
          let [ my_net; peer_net ] = fake_network.peer_networks in
          let block =
            incoming_block ~peer_net
              (Transition_frontier.best_tip peer_net.state.frontier)
          in
          let network_transition_pipe =
            Swappable.create ~name:(__MODULE__ ^ __LOC__)
              (Buffered (`Capacity 10, `Overflow (Drop_head ignore)))
          in
          Swappable.write network_transition_pipe (`Block block, `Valid_cb None) ;
          Async.Thread_safe.block_on_async_exn (fun () ->
              let%bind (_
                         : Transition_frontier.t * Transition_cache.element list
                         ) =
                run_bootstrap
                  ~timeout_duration:(Block_time.Span.of_ms 30_000L)
                  ~my_net ~network_transition_pipe ()
              in
              (* Bootstrap has finished, and the frontier controller hasn't
                 taken the pipe over yet. *)
              Swappable.write network_transition_pipe
                (`Block block, `Valid_cb None) ;
              let%bind () = Scheduler.yield_until_no_jobs_remain () in
              let%bind reader = Swappable.swap_reader network_transition_pipe in
              match%map
                Clock.with_timeout (Time.Span.of_sec 5.)
                  (Pipe_lib.Choosable_synchronous_pipe.read reader)
              with
              | `Result (`Ok _) ->
                  ()
              | `Result `Eof | `Timeout ->
                  failwith "The block that arrived after bootstrap was lost" )
          )

    let%test_unit "Blocks collected in a failed bootstrap cycle are passed on" =
      let network_transition_pipe =
        Swappable.create ~name:(__MODULE__ ^ __LOC__)
          (Buffered (`Capacity 10, `Overflow (Drop_head ignore)))
      in
      let bootstrap_status = Bootstrap_status.create () in
      (* The peer and the block it sends once the first cycle has failed, known
         once the network is generated. *)
      let peer = ref None in
      let scan_state_requests = ref 0 in
      let rec second_cycle_started () =
        let { Bootstrap_status.Snapshot.phase; bootstrap_attempts; _ } =
          Bootstrap_status.snapshot bootstrap_status
        in
        if
          bootstrap_attempts >= 2
          && Bootstrap_status.Phase.equal phase Syncing_root_ledger
        then Deferred.unit
        else
          let%bind () = after (Time.Span.of_ms 10.) in
          second_cycle_started ()
      in
      (* Answers as the peer would, except that the first answer is faulty,
         which fails the first cycle. A new cycle starts with no target, so the
         peer sends it its best tip once it has started. *)
      let get_staged_ledger_aux_and_pending_coinbases_at_hash query =
        incr scan_state_requests ;
        let peer_net, best_tip = Option.value_exn !peer in
        let fail = !scan_state_requests = 1 in
        if fail then
          don't_wait_for
            (let%map () = second_cycle_started () in
             Swappable.write network_transition_pipe
               (`Block best_tip, `Valid_cb None) ) ;
        return
          (Option.map
             (Sync_handler.get_staged_ledger_aux_and_pending_coinbases_at_hash
                ~logger ~frontier:peer_net.Fake_network.state.frontier
                (Envelope.Incoming.data query) )
             ~f:(fun ( scan_state
                     , expected_merkle_root
                     , pending_coinbases
                     , protocol_states ) ->
               ( Staged_ledger.Scan_state.read_all_proofs_from_disk scan_state
               , (if fail then Ledger_hash.empty_hash else expected_merkle_root)
               , pending_coinbases
               , protocol_states ) ) )
      in
      Quickcheck.test ~trials:1
        Fake_network.Generator.(
          gen ~precomputed_values ~verifier ~max_frontier_length
            ~ledger_sync_config
            [ fresh_peer
            ; peer_with_branch_custom_rpc
                ~frontier_branch_size:((max_frontier_length * 2) + 2)
                ~get_staged_ledger_aux_and_pending_coinbases_at_hash
                ?get_some_initial_peers:None ?answer_sync_ledger_query:None
                ?get_ancestry:None ?get_best_tip:None
                ?get_transition_knowledge:None ?get_transition_chain_proof:None
                ?get_transition_chain:None ?get_completed_snarks:None
            ])
        ~f:(fun fake_network ->
          let [ my_net; peer_net ] = fake_network.peer_networks in
          let peer_frontier = peer_net.state.frontier in
          let best_tip = Transition_frontier.best_tip peer_frontier in
          let parent =
            Transition_frontier.find peer_frontier
              (Transition_frontier.Breadcrumb.parent_hash best_tip)
            |> Option.value_exn
          in
          peer := Some (peer_net, incoming_block ~peer_net best_tip) ;
          Swappable.write network_transition_pipe
            (`Block (incoming_block ~peer_net parent), `Valid_cb None) ;
          let _, collected =
            Async.Thread_safe.block_on_async_exn (fun () ->
                run_bootstrap ~bootstrap_status
                  ~timeout_duration:(Block_time.Span.of_ms 60_000L)
                  ~my_net ~network_transition_pipe () )
          in
          assert (!scan_state_requests >= 2) ;
          assert (
            List.exists collected ~f:(fun element ->
                State_hash.equal
                  (collected_state_hash element)
                  (Transition_frontier.Breadcrumb.state_hash parent) ) ) )

    let%test_unit "A scan state with other constants than the node's is \
                   rejected" =
      Quickcheck.test ~trials:1
        Fake_network.Generator.(
          gen ~precomputed_values ~verifier ~max_frontier_length
            ~ledger_sync_config
            [ fresh_peer
            ; peer_with_branch
                ~frontier_branch_size:((max_frontier_length * 2) + 2)
            ])
        ~f:(fun fake_network ->
          let [ my_net; peer_net ] = fake_network.peer_networks in
          let frontier = peer_net.state.frontier in
          let root = Transition_frontier.root frontier in
          let bootstrap =
            make_non_running_bootstrap
              ~genesis_root:
                ( Transition_frontier.Breadcrumb.validated_transition root
                |> Mina_block.Validated.remember )
              ~network:my_net.network
          in
          let scan_state, merkle_root, pending_coinbases, protocol_states =
            Sync_handler.get_staged_ledger_aux_and_pending_coinbases_at_hash
              ~logger ~frontier
              (Transition_frontier.Breadcrumb.state_hash root)
            |> Option.value_exn
          in
          let handle ~constraint_constants =
            Async.Thread_safe.block_on_async_exn (fun () ->
                handle_scan_state_and_aux ~logger
                  ~expected_staged_ledger_hash:
                    (Transition_frontier.Breadcrumb.staged_ledger_hash root)
                  ~temp_snarked_ledger:
                    (Transition_frontier.root_snarked_ledger frontier)
                  ~verifier ~constraint_constants
                  ~signature_kind:Context.signature_kind
                  ~proof_cache_db:Context.proof_cache_db bootstrap
                  ( Staged_ledger.Scan_state.read_all_proofs_from_disk scan_state
                  , merkle_root
                  , pending_coinbases
                  , protocol_states ) )
            |> snd
          in
          assert (Or_error.is_ok (handle ~constraint_constants)) ;
          assert (
            Or_error.is_error
              (handle
                 ~constraint_constants:
                   { constraint_constants with
                     work_delay = constraint_constants.work_delay + 1
                   } ) ) )

    let%test_unit "A peer's scan state, merkle root and protocol states are \
                   checked" =
      Quickcheck.test ~trials:1
        Fake_network.Generator.(
          gen ~precomputed_values ~verifier ~max_frontier_length
            ~ledger_sync_config
            [ fresh_peer
            ; peer_with_branch
                ~frontier_branch_size:((max_frontier_length * 2) + 2)
            ])
        ~f:(fun fake_network ->
          let [ my_net; peer_net ] = fake_network.peer_networks in
          let frontier = peer_net.state.frontier in
          let root = Transition_frontier.root frontier in
          let bootstrap =
            make_non_running_bootstrap
              ~genesis_root:
                ( Transition_frontier.Breadcrumb.validated_transition root
                |> Mina_block.Validated.remember )
              ~network:my_net.network
          in
          let scan_state, merkle_root, pending_coinbases, protocol_states =
            Sync_handler.get_staged_ledger_aux_and_pending_coinbases_at_hash
              ~logger ~frontier
              (Transition_frontier.Breadcrumb.state_hash root)
            |> Option.value_exn
          in
          let handle ?(merkle_root = merkle_root)
              ?(protocol_states = protocol_states) () =
            Async.Thread_safe.block_on_async_exn (fun () ->
                handle_scan_state_and_aux ~logger
                  ~expected_staged_ledger_hash:
                    (Transition_frontier.Breadcrumb.staged_ledger_hash root)
                  ~temp_snarked_ledger:
                    (Transition_frontier.root_snarked_ledger frontier)
                  ~verifier ~constraint_constants
                  ~signature_kind:Context.signature_kind
                  ~proof_cache_db:Context.proof_cache_db bootstrap
                  ( Staged_ledger.Scan_state.read_all_proofs_from_disk scan_state
                  , merkle_root
                  , pending_coinbases
                  , protocol_states ) )
            |> snd
          in
          let expect_error name result =
            if Or_error.is_ok result then failwithf "%s was accepted" name ()
          in
          ( match handle () with
          | Ok _ ->
              ()
          | Error e ->
              failwithf "the honest parts were rejected: %s"
                (Error.to_string_hum e) () ) ;
          assert (not (List.is_empty protocol_states)) ;
          let state_hash s = (Protocol_state.hashes s).state_hash in
          let required = List.map protocol_states ~f:state_hash in
          (* A valid protocol state that the scan state doesn't need. *)
          let root_state =
            List.find_exn
              [ Transition_frontier.Breadcrumb.protocol_state root
              ; With_hash.data
                  (Precomputed_values.genesis_state_with_hashes
                     precomputed_values )
              ]
              ~f:(fun s ->
                not (List.mem required (state_hash s) ~equal:State_hash.equal)
                )
          in
          expect_error "a wrong merkle root"
            (handle ~merkle_root:Ledger_hash.empty_hash ()) ;
          expect_error "an extra protocol state"
            (handle ~protocol_states:(root_state :: protocol_states) ()) ;
          expect_error "a missing protocol state"
            (handle ~protocol_states:(List.tl_exn protocol_states) ()) ;
          expect_error "a protocol state replaced by another"
            (handle
               ~protocol_states:(root_state :: List.tl_exn protocol_states)
               () ) )

    let%test_unit "reconstruct staged_ledgers using \
                   of_scan_state_and_snarked_ledger" =
      Quickcheck.test ~trials:1
        (Transition_frontier.For_tests.gen ~precomputed_values ~verifier
           ~max_length:max_frontier_length ~size:max_frontier_length () )
        ~f:(fun frontier ->
          Thread_safe.block_on_async_exn
          @@ fun () ->
          Deferred.List.iter (Transition_frontier.all_breadcrumbs frontier)
            ~f:(fun breadcrumb ->
              let staged_ledger =
                Transition_frontier.Breadcrumb.staged_ledger breadcrumb
              in
              let expected_merkle_root =
                Staged_ledger.ledger staged_ledger |> Ledger.merkle_root
              in
              let snarked_ledger =
                Transition_frontier.root_snarked_ledger frontier
                |> Root_ledger.as_masked
              in
              let snarked_local_state =
                Transition_frontier.root frontier
                |> Transition_frontier.Breadcrumb.protocol_state
                |> Protocol_state.blockchain_state
                |> Blockchain_state.snarked_local_state
              in
              let scan_state = Staged_ledger.scan_state staged_ledger in
              let get_state hash =
                match Transition_frontier.find_protocol_state frontier hash with
                | Some protocol_state ->
                    Ok protocol_state
                | None ->
                    Or_error.errorf
                      !"Protocol state (for scan state transactions) for \
                        %{sexp:State_hash.t} not found"
                      hash
              in
              let pending_coinbases =
                Staged_ledger.pending_coinbase_collection staged_ledger
              in
              let%map actual_staged_ledger =
                Staged_ledger.of_scan_state_pending_coinbases_and_snarked_ledger
                  ~scan_state ~logger ~verifier ~constraint_constants
                  ~snarked_ledger ~snarked_local_state ~expected_merkle_root
                  ~pending_coinbases ~get_state ~signature_kind:Testnet
                |> Deferred.Or_error.ok_exn
              in
              let height =
                Transition_frontier.Breadcrumb.consensus_state breadcrumb
                |> Consensus.Data.Consensus_state.blockchain_length
                |> Mina_numbers.Length.to_int
              in
              [%test_eq: Staged_ledger_hash.t]
                ~message:
                  (sprintf "mismatch of staged ledger hash height %d" height)
                (Transition_frontier.Breadcrumb.staged_ledger_hash breadcrumb)
                (Staged_ledger.hash actual_staged_ledger) ) )

    (*
    let%test_unit "if we see a new transition that is better than the \
                   transition that we are syncing from, than we should \
                   retarget our root" =
      Quickcheck.test ~trials:1
        Fake_network.Generator.(
          gen ~max_frontier_length
            [ fresh_peer
            ; peer_with_branch ~frontier_branch_size:max_frontier_length
            ; peer_with_branch
                ~frontier_branch_size:((max_frontier_length * 2) + 2) ])
        ~f:(fun fake_network ->
          let [me; weaker_chain; stronger_chain] =
            fake_network.peer_networks
          in
          let transition_reader, transition_writer =
            Pipe_lib.Strict_pipe.create ~name:(__MODULE__ ^ __LOC__)
              (Buffered (`Capacity 10, `Overflow Drop_head))
          in
          Envelope.Incoming.wrap
            ~data:
              ( Transition_frontier.best_tip weaker_chain.state.frontier
              |> Transition_frontier.Breadcrumb.validated_transition
              |> Mina_block.Validated.to_initial_validated )
            ~sender:
              (Envelope.Sender.Remote
                 (weaker_chain.peer.host, weaker_chain.peer.peer_id))
          |> Pipe_lib.Strict_pipe.Writer.write transition_writer ;
          Envelope.Incoming.wrap
            ~data:
              ( Transition_frontier.best_tip stronger_chain.state.frontier
              |> Transition_frontier.Breadcrumb.validated_transition
              |> Mina_block.Validated.to_initial_validated )
            ~sender:
              (Envelope.Sender.Remote
                 (stronger_chain.peer.host, stronger_chain.peer.peer_id))
          |> Pipe_lib.Strict_pipe.Writer.write transition_writer ;
          let new_frontier, sorted_external_transitions =
            Async.Thread_safe.block_on_async_exn (fun () ->
                run_bootstrap
                  ~timeout_duration:(Block_time.Span.of_ms 60_000L)
                  ~my_net:me ~transition_reader )
          in
          assert_transitions_increasingly_sorted
            ~root:(Transition_frontier.root new_frontier)
            sorted_external_transitions ;
          [%test_result: Ledger_hash.t]
            ( Ledger.Db.merkle_root
            @@ Transition_frontier.root_snarked_ledger new_frontier )
            ~expect:
              ( Ledger.Db.merkle_root
              @@ Transition_frontier.root_snarked_ledger
                   stronger_chain.state.frontier ) )
*)
  end )
