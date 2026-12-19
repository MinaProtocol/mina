open Core_kernel
open Async_kernel
open Pipe_lib
open Network_peer
open Mina_numbers

module type CONTEXT = sig
  val logger : Logger.t

  val precomputed_values : Precomputed_values.t

  val constraint_constants : Genesis_constants.Constraint_constants.t

  val consensus_constants : Consensus.Constants.t

  val ledger_sync_config : Syncable_ledger.daemon_config

  val proof_cache_db : Proof_cache_tag.cache_db

  val signature_kind : Mina_signature_kind.t
end

type Structured_log_events.t += Starting_transition_frontier_controller
  [@@deriving
    register_event { msg = "Starting transition frontier controller phase" }]

type Structured_log_events.t += Starting_bootstrap_controller
  [@@deriving register_event { msg = "Starting bootstrap controller phase" }]

let create_buffered_pipe ?name ~f () =
  Strict_pipe.create ?name (Buffered (`Capacity 50, `Overflow (Drop_head f)))

let block_or_header_to_header_hashed b_or_h =
  match b_or_h with
  | `Block b ->
      With_hash.map ~f:Mina_block.header @@ fst @@ Envelope.Incoming.data b
  | `Header h ->
      fst @@ Envelope.Incoming.data h

let block_or_header_to_header_hashed_with_validation b_or_h =
  match b_or_h with
  | `Block b ->
      Mina_block.Validation.to_header (Envelope.Incoming.data b)
  | `Header h ->
      Envelope.Incoming.data h

let block_or_header_to_hash
    (b_or_h :
      [ `Block of
        Mina_block.Validation.initial_valid_with_block Envelope.Incoming.t
      | `Header of
        Mina_block.Validation.initial_valid_with_header Envelope.Incoming.t ] )
    =
  With_hash.hash (block_or_header_to_header_hashed b_or_h)

let to_consensus_state h =
  Mina_block.Validation.header_with_hash h
  |> With_hash.map
       ~f:
         (Fn.compose Mina_state.Protocol_state.consensus_state
            Mina_block.Header.protocol_state )

(** The running frontier controller: the frontier it runs on, where the
    blocks we produce go, and how to stop it. *)
type participating =
  { generation : Transition_frontier.Generation.t
        (** The generation of the controller's frontier. *)
  ; producer_transition_writer :
      ( Transition_frontier.Breadcrumb.t
      , Strict_pipe.synchronous
      , unit Deferred.t )
      Strict_pipe.Writer.t
  ; stop : unit Ivar.t  (** Filled to start draining the controller. *)
  ; drained : unit Ivar.t
        (** Filled once it has drained, and its frontier can be closed. *)
  }

(** Which controller the transition router is running. No blocks are produced
    while bootstrapping, except in a rare race between bootstrap and block
    creation, so produced blocks only go anywhere while participating. *)
type phase =
  | Starting  (** Neither controller has started yet. *)
  | Bootstrapping
  | Draining of participating
      (** The frontier controller is being stopped, and its frontier closed,
          before bootstrapping or shutting down. *)
  | Participating of participating

(** Start leaving the frontier controller, if it is running: move to
    [Draining], and return the controller. [None] if the controller isn't
    running, including when the router is already leaving it. *)
let start_draining phase =
  match !phase with
  | Participating participating ->
      phase := Draining participating ;
      Some participating
  | Starting | Bootstrapping | Draining _ ->
      None

(** Stop the frontier controller, and wait for it to drain. The blocks we
    produce no longer reach it. *)
let drain { producer_transition_writer; stop; drained; _ } =
  Strict_pipe.Writer.kill producer_transition_writer ;
  Ivar.fill_if_empty stop () ;
  Ivar.read drained

(** Drain the frontier controller if it is running, or wait for the drain
    already under way, so that its frontier can be closed. *)
let stop_participating phase =
  match start_draining phase with
  | Some participating ->
      drain participating
  | None -> (
      match !phase with
      | Draining { drained; _ } ->
          Ivar.read drained
      | Starting | Bootstrapping | Participating _ ->
          Deferred.unit )

(** Where a block we produced goes: to the frontier controller, if it is
    running on the frontier the block was built on. A block built on an
    earlier frontier is stale, because its staged ledger extends that
    frontier's, which has been closed. *)
let produced_block_destination phase ~built_on =
  match !phase with
  | Participating participating ->
      if Transition_frontier.Generation.equal participating.generation built_on
      then `Controller participating
      else `Stale
  | Starting | Bootstrapping | Draining _ ->
      `No_controller

let%test_unit "Only the first trigger starts draining" =
  let _reader, producer_transition_writer =
    Strict_pipe.create ~name:"test producer transitions" Synchronous
  in
  let phase =
    ref
      (Participating
         { generation = Transition_frontier.Generation.create ()
         ; producer_transition_writer
         ; stop = Ivar.create ()
         ; drained = Ivar.create ()
         } )
  in
  assert (Option.is_some (start_draining phase)) ;
  assert (Option.is_none (start_draining phase)) ;
  match !phase with
  | Draining _ ->
      ()
  | Starting | Bootstrapping | Participating _ ->
      failwith "expected to be draining"

let%test_unit "Stopping drains the controller once, and waits for the drain" =
  Async.Thread_safe.block_on_async_exn (fun () ->
      let _reader, producer_transition_writer =
        Strict_pipe.create ~name:"test producer transitions" Synchronous
      in
      let stop = Ivar.create () and drained = Ivar.create () in
      let phase =
        ref
          (Participating
             { generation = Transition_frontier.Generation.create ()
             ; producer_transition_writer
             ; stop
             ; drained
             } )
      in
      let first = stop_participating phase in
      assert (Ivar.is_full stop) ;
      assert (Strict_pipe.Writer.is_closed producer_transition_writer) ;
      let second = stop_participating phase in
      let%bind () = Async.Scheduler.yield_until_no_jobs_remain () in
      assert (not (Deferred.is_determined first || Deferred.is_determined second) ) ;
      Ivar.fill drained () ;
      Deferred.both first second |> Deferred.ignore_m )

let%test_unit "Produced blocks reach only the controller of their frontier" =
  let _reader, producer_transition_writer =
    Strict_pipe.create ~name:"test producer transitions" Synchronous
  in
  let generation = Transition_frontier.Generation.create () in
  let earlier = Transition_frontier.Generation.create () in
  let phase =
    ref
      (Participating
         { generation
         ; producer_transition_writer
         ; stop = Ivar.create ()
         ; drained = Ivar.create ()
         } )
  in
  ( match produced_block_destination phase ~built_on:generation with
  | `Controller _ ->
      ()
  | `Stale | `No_controller ->
      failwith "expected the controller" ) ;
  ( match produced_block_destination phase ~built_on:earlier with
  | `Stale ->
      ()
  | `Controller _ | `No_controller ->
      failwith "expected a stale block" ) ;
  ignore (start_draining phase : participating option) ;
  match produced_block_destination phase ~built_on:generation with
  | `No_controller ->
      ()
  | `Controller _ | `Stale ->
      failwith "expected no controller while draining"

(** What the transition router shares between the controllers it starts. *)
type t =
  { context : (module CONTEXT)
  ; trust_system : Trust_system.t
  ; verifier : Verifier.t
  ; network : Mina_networking.t
  ; time_controller : Block_time.Controller.t
  ; get_completed_work :
         Transaction_snark_work.Statement.t
      -> Transaction_snark_work.Checked.t option
  ; phase : phase ref
  ; verified_transition_writer :
      ( [ `Transition of Mina_block.Validated.t ]
        * [ `Source of [ `Gossip | `Catchup | `Internal ] ]
        * [ `Valid_cb of Mina_net2.Validation_callback.t option ]
      , Strict_pipe.drop_head Strict_pipe.buffered
      , unit )
      Strict_pipe.Writer.t
  ; network_transition_pipe :
      ( [ `Block of Mina_block.initial_valid_block Envelope.Incoming.t
        | `Header of Mina_block.initial_valid_header Envelope.Incoming.t ]
        * [ `Valid_cb of Mina_net2.Validation_callback.t option ]
      , unit )
      Strict_pipe.Swappable.t
  ; frontier_w : Transition_frontier.t option Broadcast_pipe.Writer.t
  ; consensus_local_state : Consensus.Data.Local_state.t
  ; persistent_root : Transition_frontier.Persistent_root.t
  ; persistent_frontier : Transition_frontier.Persistent_frontier.t
  ; cache_exceptions : bool
  ; bootstrap_status : Bootstrap_status.t
  }

let start_transition_frontier_controller ?transaction_pool_proxy t
    ~collected_transitions frontier =
  let (module Context : CONTEXT) = t.context in
  let { trust_system
      ; verifier
      ; network
      ; time_controller
      ; get_completed_work
      ; phase
      ; verified_transition_writer
      ; cache_exceptions
      ; network_transition_pipe
      ; frontier_w
      ; bootstrap_status
      ; _
      } =
    t
  in
  let open Context in
  [%str_log info] Starting_transition_frontier_controller ;
  Bootstrap_status.set_phase bootstrap_status Participating ;
  let producer_transition_reader, producer_transition_writer =
    Strict_pipe.create ~name:"transition frontier: producer transition"
      Synchronous
  in
  let stop = Ivar.create () in
  let drained = Ivar.create () in
  phase :=
    Participating
      { generation = Transition_frontier.generation frontier
      ; producer_transition_writer
      ; stop
      ; drained
      } ;
  Broadcast_pipe.Writer.write frontier_w (Some frontier) |> don't_wait_for ;
  let start_and_iterate =
    let%bind transition_frontier_controller_reader =
      Strict_pipe.Swappable.swap_reader network_transition_pipe
    in
    let new_verified_transition_reader =
      Transition_frontier_controller.run ?transaction_pool_proxy
        ~context:(module Context)
        ~trust_system ~verifier ~network ~time_controller ~collected_transitions
        ~frontier ~get_completed_work
        ~network_transition_reader:transition_frontier_controller_reader
        ~producer_transition_reader ~stop:(Ivar.read stop) ~drained
        ~cache_exceptions
    in
    Strict_pipe.Reader.iter new_verified_transition_reader
      ~f:
        (Fn.compose Deferred.return
           (Strict_pipe.Writer.write verified_transition_writer) )
  in
  don't_wait_for start_and_iterate

let start_bootstrap_controller t ~initial_root_transition ~best_seen_transition
    =
  let (module Context : CONTEXT) = t.context in
  let { trust_system
      ; verifier
      ; network
      ; phase
      ; network_transition_pipe
      ; consensus_local_state
      ; frontier_w
      ; persistent_root
      ; persistent_frontier
      ; bootstrap_status
      ; _
      } =
    t
  in
  let open Context in
  [%str_log info] Starting_bootstrap_controller ;
  Bootstrap_status.start_bootstrap bootstrap_status ;
  phase := Bootstrapping ;
  let f b_or_h =
    Strict_pipe.Swappable.write network_transition_pipe (b_or_h, `Valid_cb None) ;
    let sender =
      match b_or_h with
      | `Block b ->
          Envelope.Incoming.sender b
      | `Header h ->
          Envelope.Incoming.sender h
    in
    match sender with Remote r -> [ r ] | Local -> []
  in
  let preferred_peers = Option.value_map ~f ~default:[] best_seen_transition in
  don't_wait_for (Broadcast_pipe.Writer.write frontier_w None) ;

  upon
    (Bootstrap_controller.run
       ~context:(module Context)
       ~trust_system ~verifier ~network ~consensus_local_state
       ~network_transition_pipe ~persistent_frontier ~persistent_root
       ~initial_root_transition ~preferred_peers ~bootstrap_status )
    (fun (new_frontier, collected_transitions) ->
      start_transition_frontier_controller t ~collected_transitions new_frontier
      )
  |> Fn.const ()

let download_best_tip ~context:(module Context : CONTEXT) ~notify_online
    ~network ~verifier ~trust_system ~most_recent_valid_block_writer
    ~genesis_constants =
  let open Context in
  let num_peers = 16 in
  let%bind peers = Mina_networking.random_peers network num_peers in
  [%log info] "Requesting peers for their best tip to do initialization" ;
  let%bind tips =
    Deferred.List.filter_map ~how:`Parallel peers ~f:(fun peer ->
        let open Deferred.Let_syntax in
        match%bind
          Mina_networking.get_best_tip
            ~heartbeat_timeout:(Time_ns.Span.of_min 1.)
            ~timeout:(Time.Span.of_min 1.) network peer
        with
        | Error e ->
            [%log debug]
              ~metadata:
                [ ("peer", Network_peer.Peer.to_yojson peer)
                ; ("error", Error_json.error_to_yojson e)
                ]
              "Couldn't get best tip from peer: $error" ;
            return None
        | Ok peer_best_tip -> (
            [%log debug]
              ~metadata:
                [ ("peer", Network_peer.Peer.to_yojson peer)
                ; ( "length"
                  , Length.to_yojson
                      ( Mina_block.Stable.Latest.header peer_best_tip.data
                      |> Mina_block.Header.blockchain_length ) )
                ]
              "Successfully downloaded best tip with $length from $peer" ;
            (* TODO: Use batch verification instead *)
            match%bind
              Best_tip_prover.verify ~verifier ~genesis_constants
                ~precomputed_values
              @@ Mina_block.Proof_carrying.to_header_data
                   ~to_header:Mina_block.Stable.Latest.header peer_best_tip
            with
            | Error e ->
                [%log warn]
                  ~metadata:
                    [ ("peer", Network_peer.Peer.to_yojson peer)
                    ; ("error", Error_json.error_to_yojson e)
                    ]
                  "Peer sent us bad proof for their best tip" ;
                let%map () =
                  Trust_system.(
                    record trust_system logger peer
                      Actions.
                        ( Violated_protocol
                        , Some ("Peer sent us bad proof for their best tip", [])
                        ))
                in
                None
            | Ok (`Root _, `Best_tip candidate_best_tip) -> (
                [%log debug]
                  ~metadata:[ ("peer", Network_peer.Peer.to_yojson peer) ]
                  "Successfully verified best tip from $peer" ;
                let body =
                  Mina_block.Stable.Latest.body peer_best_tip.data
                  |> Staged_ledger_diff.Body.write_all_proofs_to_disk
                       ~signature_kind ~proof_cache_db
                in
                match
                  Mina_block.Validation.with_body candidate_best_tip body
                  |> Mina_block.Validation.validate_block_contents
                       ~precomputed_values
                with
                | Error e ->
                    let error =
                      Error_json.error_to_yojson
                        (Mina_block.Validation.block_contents_error_to_error e)
                    in
                    [%log warn]
                      ~metadata:
                        [ ("peer", Network_peer.Peer.to_yojson peer)
                        ; ("error", error)
                        ]
                      "Peer sent us an invalid best tip: $error" ;
                    let%map () =
                      Trust_system.(
                        record trust_system logger peer
                          Actions.
                            ( Violated_protocol
                            , Some
                                ( "Peer sent us an invalid best tip: $error"
                                , [ ("error", error) ] ) ))
                    in
                    None
                | Ok best_tip ->
                    return
                      (Some
                         (Envelope.Incoming.wrap_peer
                            ~data:{ peer_best_tip with data = best_tip }
                            ~sender:peer ) ) ) ) )
  in
  [%log debug]
    ~metadata:
      [ ("actual", `Int (List.length tips)); ("expected", `Int num_peers) ]
    "Finished requesting tips. Got $actual / $expected" ;
  let%map () = notify_online () in
  let res =
    List.fold tips ~init:None ~f:(fun acc enveloped_candidate_best_tip ->
        Option.merge acc (Option.return enveloped_candidate_best_tip)
          ~f:(fun enveloped_existing_best_tip enveloped_candidate_best_tip ->
            let f x =
              Mina_block.Validation.block_with_hash x
              |> With_hash.map ~f:Mina_block.consensus_state
            in
            match
              Consensus.Hooks.select
                ~context:(module Context)
                ~existing:(f enveloped_existing_best_tip.data.data)
                ~candidate:(f enveloped_candidate_best_tip.data.data)
            with
            | `Keep ->
                enveloped_existing_best_tip
            | `Take ->
                enveloped_candidate_best_tip ) )
  in
  Option.iter res ~f:(fun best ->
      let best_tip = best.data.data in
      let best_tip_length =
        Mina_block.Validation.block best_tip
        |> Mina_block.blockchain_length |> Length.to_int
      in
      Mina_metrics.Transition_frontier.update_max_blocklength_observed
        best_tip_length ;
      don't_wait_for
      @@ Broadcast_pipe.Writer.write most_recent_valid_block_writer
      @@ Mina_block.Validation.to_header best_tip ) ;
  Option.map res
    ~f:
      (Envelope.Incoming.map
         ~f:(fun { Proof_carrying_data.data; proof = path, root } ->
           Ledger_catchup.Best_tip_lru.add
             { Proof_carrying_data.data =
                 Mina_block.Validation.block_with_hash data
                 |> Mina_base.State_hash.With_state_hashes.state_hash
             ; proof = (path, Mina_block.Stable.Latest.header root)
             } ;
           data ) )

let load_frontier ~context:(module Context : CONTEXT) ~verifier
    ~persistent_frontier ~persistent_root ~consensus_local_state =
  let open Context in
  match%map
    Transition_frontier.load
      ~context:(module Context)
      ~verifier ~consensus_local_state ~persistent_root ~persistent_frontier ()
  with
  | Ok frontier ->
      [%log info] "Successfully loaded frontier" ;
      Some frontier
  | Error `Persistent_frontier_malformed ->
      failwith
        "persistent frontier unexpectedly malformed -- this should not happen \
         with retry enabled"
  | Error `Bootstrap_required ->
      [%log warn]
        "Fast forward has not been implemented. Bootstrapping instead." ;
      None
  | Error (`Failure e) ->
      failwith ("failed to initialize transition frontier: " ^ e)
  | Error `Snarked_ledger_mismatch ->
      [%log warn] "Persistent database is out of sync with snarked_ledger" ;
      None

let wait_for_high_connectivity ~logger ~network ~is_seed =
  if is_seed then (
    [%log info]
      "We are seed, not waiting for peers to show up, start initialization" ;
    Deferred.unit )
  else
    let connectivity_time_upperbound = 60.0 in
    let high_connectivity =
      Mina_networking.on_first_high_connectivity network ~f:Fn.id
    in
    match%bind
      Timeout_lib.Core_time_ns.await
        ~timeout_duration:(Time_ns.Span.of_sec connectivity_time_upperbound)
        () high_connectivity
    with
    | `Ok () ->
        [%log info] "Already connected to enough peers, start initialization" ;
        Deferred.unit
    | `Timeout ->
        let%bind peers = Mina_networking.peers network in
        if List.is_empty peers then (
          [%log error]
            "Failed to find any peers during initialization (crashing because \
             this is not a seed node)" ;
          exit 1 )
        else (
          [%log warn]
            ~metadata:
              [ ("num peers", `Int (List.length peers))
              ; ( "max seconds to wait for high connectivity"
                , `Float connectivity_time_upperbound )
              ]
            "Will start initialization without connecting to too many peers" ;
          Deferred.unit )

let initialize t ~transaction_pool_proxy ~sync_local_state ~is_seed
    ~is_demo_mode ~most_recent_valid_block_writer ~notify_online =
  let (module Context : CONTEXT) = t.context in
  let { trust_system
      ; verifier
      ; network
      ; frontier_w
      ; persistent_root
      ; persistent_frontier
      ; consensus_local_state
      ; bootstrap_status
      ; _
      } =
    t
  in
  let open Context in
  [%log info] "Initializing transition router" ;
  let%bind () =
    if is_demo_mode then return ()
    else (
      Bootstrap_status.set_phase bootstrap_status Waiting_for_peers ;
      wait_for_high_connectivity ~logger ~network ~is_seed )
  in
  let genesis_constants =
    Precomputed_values.genesis_constants precomputed_values
  in
  Bootstrap_status.set_phase bootstrap_status Fetching_best_tip ;
  match%bind
    Deferred.both
      (download_best_tip
         ~context:(module Context)
         ~notify_online ~network ~verifier ~trust_system
         ~most_recent_valid_block_writer ~genesis_constants )
      (load_frontier
         ~context:(module Context)
         ~verifier ~persistent_frontier ~persistent_root ~consensus_local_state )
  with
  | best_seen_transition, None ->
      [%log info] "Unable to load frontier; starting bootstrap" ;
      let%map initial_root_transition =
        Persistent_frontier.(
          with_instance_exn persistent_frontier
            ~f:(Instance.get_root_transition ~signature_kind ~proof_cache_db))
        >>| Result.ok_or_failwith
      in
      start_bootstrap_controller t ~initial_root_transition
        ~best_seen_transition:
          (Option.map ~f:(fun x -> `Block x) best_seen_transition)
  | Some best_tip, Some frontier
    when Transition_handler.Catchup_classifier.orphans_anchor
           ~context:(module Context)
           frontier
           ( best_tip |> Envelope.Incoming.data
           |> Mina_block.Validation.to_header ) ->
      [%log info]
        ~metadata:
          [ ( "length"
            , `Int
                (Unsigned.UInt32.to_int
                   ( Mina_block.blockchain_length
                   @@ Mina_block.Validation.block best_tip.data ) ) )
          ]
        "Network best tip is too new to catchup to (best_tip with $length); \
         starting bootstrap" ;
      let initial_root_transition =
        Transition_frontier.(Breadcrumb.validated_transition (root frontier))
      in
      let%map () = Transition_frontier.close ~loc:__LOC__ frontier in
      start_bootstrap_controller t ~initial_root_transition
        ~best_seen_transition:(Some (`Block best_tip))
  | best_tip_opt, Some frontier ->
      let collected_transitions =
        match best_tip_opt with
        | Some best_tip ->
            [%log info]
              ~metadata:
                [ ( "length"
                  , `Int
                      (Unsigned.UInt32.to_int
                         ( Mina_block.blockchain_length
                         @@ Mina_block.Validation.block best_tip.data ) ) )
                ]
              "Network best tip is recent enough to catchup to (best_tip with \
               $length); syncing local state and starting participation" ;
            [ (Envelope.Incoming.map ~f:(fun x -> `Block x) best_tip, None) ]
        | None ->
            [%log info]
              "Successfully loaded frontier, but failed downloaded best tip \
               from network" ;
            []
      in
      let curr_best_tip = Transition_frontier.best_tip frontier in
      let%map () =
        if not sync_local_state then (
          [%log info] "Not syncing local state, should only occur in tests" ;
          (* make frontier available for tests *)
          Broadcast_pipe.Writer.write frontier_w (Some frontier) )
        else
          match
            Consensus.Hooks.required_local_state_sync
              ~constants:precomputed_values.consensus_constants
              ~consensus_state:
                (Transition_frontier.Breadcrumb.consensus_state curr_best_tip)
              ~local_state:consensus_local_state
          with
          | None ->
              [%log info] "Local state already in sync" ;
              Deferred.unit
          | Some sync_jobs -> (
              [%log info] "Local state is out of sync; " ;
              Bootstrap_status.set_phase bootstrap_status Syncing_epoch_ledgers ;
              match%map
                Consensus.Hooks.sync_local_state
                  ~local_state:consensus_local_state
                  ~glue_sync_ledger:(Mina_networking.glue_sync_ledger network)
                  ~context:(module Context)
                  ~trust_system ~bootstrap_status sync_jobs
              with
              | Error e ->
                  Error.tag e ~tag:"Local state sync failed" |> Error.raise
              | Ok () ->
                  () )
      in
      start_transition_frontier_controller ?transaction_pool_proxy t
        ~collected_transitions frontier

let wait_till_genesis ~logger ~time_controller
    ~(precomputed_values : Precomputed_values.t) =
  let module Time = Block_time in
  let now = Time.now time_controller in
  let consensus_constants = precomputed_values.consensus_constants in
  let genesis_state_timestamp = consensus_constants.genesis_state_timestamp in
  try
    Consensus.Hooks.is_genesis_epoch ~constants:consensus_constants now
    |> Fn.const Deferred.unit
  with Invalid_argument _ ->
    let time_till_genesis = Time.diff genesis_state_timestamp now in
    [%log warn]
      ~metadata:
        [ ( "time_till_genesis"
          , `Int (Int64.to_int_exn (Time.Span.to_ms time_till_genesis)) )
        ]
      "Node started before the chain start time: waiting $time_till_genesis \
       milliseconds before starting participation" ;
    let rec logger_loop () =
      let%bind () = after (Time_ns.Span.of_sec 30.) in
      let now = Time.now time_controller in
      try
        Consensus.Hooks.is_genesis_epoch ~constants:consensus_constants now
        |> Fn.const Deferred.unit
      with Invalid_argument _ ->
        let tm_remaining = Time.diff genesis_state_timestamp now in
        [%log debug]
          "Time before the chain start time. Waiting $tm_remaining \
           milliseconds before starting participation"
          ~metadata:
            [ ( "tm_remaining"
              , `Int (Int64.to_int_exn @@ Time.Span.to_ms tm_remaining) )
            ] ;
        logger_loop ()
    in
    Time.Timeout.await ~timeout_duration:time_till_genesis time_controller
      (logger_loop ())
    |> Deferred.ignore_m

(** Make a valid block or header the most recent valid block, if consensus
    prefers it to the current one. *)
let update_most_recent_valid_block ~context:(module Context : CONTEXT)
    ~get_most_recent_valid_block ~most_recent_valid_block_writer (b_or_h, _) =
  let header_with_hash =
    block_or_header_to_header_hashed_with_validation b_or_h
  in
  let current_header_with_hash = get_most_recent_valid_block () in
  if
    Consensus.Hooks.equal_select_status `Take
      (Consensus.Hooks.select
         ~context:(module Context)
         ~existing:(to_consensus_state current_header_with_hash)
         ~candidate:(to_consensus_state header_with_hash) )
  then
    (* TODO: do we need to push valid_cb? *)
    Broadcast_pipe.Writer.write most_recent_valid_block_writer header_with_hash
  else Deferred.unit

(** If a valid block or header shows the frontier is too far behind to catch
    up, stop the frontier controller and start bootstrapping; either way, pass
    the transition on to whichever controller is reading. *)
let route_valid_transition t ~get_current_frontier (b_or_h, `Valid_cb vc) =
  let (module Context : CONTEXT) = t.context in
  let { phase; network_transition_pipe; _ } = t in
  don't_wait_for
  @@ let%map () =
       let header_with_hash =
         block_or_header_to_header_hashed_with_validation b_or_h
       in
       match get_current_frontier () with
       | Some frontier ->
           if
             Transition_handler.Catchup_classifier.orphans_anchor
               ~context:(module Context)
               frontier header_with_hash
           then
             match start_draining phase with
             | Some participating ->
                 let initial_root_transition =
                   Transition_frontier.(
                     Breadcrumb.validated_transition (root frontier))
                 in
                 let%bind () = drain participating in
                 let%map () = Transition_frontier.close ~loc:__LOC__ frontier in
                 ignore
                 @@ start_bootstrap_controller t ~initial_root_transition
                      ~best_seen_transition:(Some b_or_h)
             | None ->
                 (* Already leaving the frontier controller: one switch to
                    bootstrap is enough. *)
                 Deferred.unit
           else Deferred.unit
       | None ->
           Deferred.unit
     in
     Strict_pipe.Swappable.write network_transition_pipe
       (b_or_h, `Valid_cb (Some vc))

(* [sync_local_state] may be `false` for tests, where we want
   to set local state in the test
*)
let run ?(sync_local_state = true) ?(cache_exceptions = false)
    ?transaction_pool_proxy ~context:(module Context : CONTEXT) ~trust_system
    ~verifier ~network ~is_seed ~is_demo_mode ~time_controller
    ~consensus_local_state ~persistent_root_location
    ~persistent_frontier_location ~get_current_frontier
    ~frontier_broadcast_writer:frontier_w ~network_transition_reader
    ~producer_transition_reader ~get_most_recent_valid_block
    ~most_recent_valid_block_writer ~get_completed_work ~notify_online
    ~ledger_backing ~bootstrap_status () =
  (* signature_kind is passed through to various callees *)
  let open Context in
  [%log info] "Starting transition router" ;
  let initialization_finish_signal = Ivar.create () in
  let verified_transition_reader, verified_transition_writer =
    let name = "verified transitions" in
    create_buffered_pipe ~name
      ~f:(fun ( `Transition (head : Mina_block.Validated.t)
              , _
              , `Valid_cb valid_cb ) ->
        Mina_metrics.(
          Counter.inc_one Pipe.Drop_on_overflow.router_verified_transitions) ;
        Mina_block.handle_dropped_transition
          (Mina_block.Validated.forget head |> With_hash.hash)
          ~pipe_name:name ~logger ?valid_cb )
      ()
  in
  let phase = ref Starting in
  O1trace.background_thread "transition_router" (fun () ->
      don't_wait_for
      @@ Strict_pipe.Reader.iter producer_transition_reader
           ~f:(fun (breadcrumb, `Built_on built_on) ->
             match produced_block_destination phase ~built_on with
             | `Controller { producer_transition_writer; _ } ->
                 Strict_pipe.Writer.write producer_transition_writer breadcrumb
             | `Stale ->
                 [%log info]
                   "Dropping block $state_hash that we produced on a frontier \
                    that has since been replaced"
                   ~metadata:
                     [ ( "state_hash"
                       , Transition_frontier.Breadcrumb.state_hash breadcrumb
                         |> Mina_base.State_hash.to_yojson )
                     ] ;
                 Deferred.unit
             | `No_controller ->
                 Deferred.unit ) ;
      Bootstrap_status.set_phase bootstrap_status Waiting_for_genesis ;
      let%bind () =
        wait_till_genesis ~logger ~time_controller ~precomputed_values
      in
      let valid_transition_reader, valid_transition_writer =
        let name = "valid transitions" in
        create_buffered_pipe ~name
          ~f:(fun head ->
            let b_or_h, `Valid_cb valid_cb = head in
            Mina_metrics.(
              Counter.inc_one Pipe.Drop_on_overflow.router_valid_transitions) ;
            Mina_block.handle_dropped_transition
              (block_or_header_to_hash b_or_h)
              ~valid_cb ~pipe_name:name ~logger )
          ()
      in
      let () =
        let initial_validate =
          unstage
            (Initial_validator.validate ~signature_kind ~proof_cache_db ~logger
               ~trust_system ~verifier ~initialization_finish_signal
               ~precomputed_values )
        in
        let initially_validate_transition
            (b_or_h, `Time_received time_received, `Valid_cb valid_cb) =
          match%map
            Monitor.try_with ~here:[%here] ~extract_exn:true ~rest:`Log
              (fun () -> initial_validate ~b_or_h ~time_received ~valid_cb)
          with
          | Ok (Ok valid_transition) ->
              Pipe_lib.Strict_pipe.Writer.write valid_transition_writer
                valid_transition
          | Ok (Error ()) ->
              ()
          | Error exn ->
              let sender =
                match b_or_h with
                | `Block b ->
                    Envelope.Incoming.sender b
                | `Header h ->
                    Envelope.Incoming.sender h
              in
              [%log error]
                "Exception while initially validating a transition from $sender"
                ~metadata:
                  [ ("sender", Envelope.Sender.to_yojson sender)
                  ; ("exn", Error_json.error_to_yojson (Error.of_exn exn))
                  ] ;
              Mina_net2.Validation_callback.fire_if_not_already_fired valid_cb
                `Ignore
        in
        O1trace.background_thread "initially_validate_blocks" (fun () ->
            Pipe_lib.Strict_pipe.Reader.iter network_transition_reader
              ~f:initially_validate_transition )
      in
      let persistent_frontier =
        Transition_frontier.Persistent_frontier.create ~logger ~verifier
          ~time_controller ~directory:persistent_frontier_location
          ~signature_kind
      in
      let persistent_root =
        Transition_frontier.Persistent_root.create ~logger
          ~backing_type:ledger_backing ~directory:persistent_root_location
          ~ledger_depth:(Precomputed_values.ledger_depth precomputed_values)
      in
      let network_transition_pipe : _ Strict_pipe.Swappable.t =
        let name = "transition_frontier_controller_pipe" in
        let drop_f (b_or_h, `Valid_cb valid_cb) =
          Mina_metrics.(
            Counter.inc_one Pipe.Drop_on_overflow.router_transitions) ;
          Mina_block.handle_dropped_transition
            (block_or_header_to_hash b_or_h)
            ?valid_cb ~pipe_name:name ~logger
        in
        Strict_pipe.Swappable.create ~name
          (Buffered (`Capacity 50, `Overflow (Drop_head drop_f)))
      in
      let t =
        { context = (module Context)
        ; trust_system
        ; verifier
        ; network
        ; time_controller
        ; get_completed_work
        ; phase
        ; verified_transition_writer
        ; network_transition_pipe
        ; frontier_w
        ; consensus_local_state
        ; persistent_root
        ; persistent_frontier
        ; cache_exceptions
        ; bootstrap_status
        }
      in
      let%map () =
        initialize t ~transaction_pool_proxy ~sync_local_state ~is_seed
          ~is_demo_mode ~most_recent_valid_block_writer ~notify_online
      in

      Ivar.fill_if_empty initialization_finish_signal () ;

      let valid_transition_reader1, valid_transition_reader2 =
        Strict_pipe.Reader.Fork.two valid_transition_reader
      in
      don't_wait_for
      @@ Strict_pipe.Reader.iter valid_transition_reader1
           ~f:
             (update_most_recent_valid_block
                ~context:(module Context)
                ~get_most_recent_valid_block ~most_recent_valid_block_writer ) ;
      don't_wait_for
      @@ Strict_pipe.Reader.iter_without_pushback valid_transition_reader2
           ~f:(route_valid_transition t ~get_current_frontier) ) ;
  ( verified_transition_reader
  , initialization_finish_signal
  , fun () -> stop_participating phase )
