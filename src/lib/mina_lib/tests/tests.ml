let%test_module "Epoch ledger sync tests" =
  ( module struct
    open Core_kernel
    open Async
    open Mina_base
    open Pipe_lib
    open Network_peer
    module Root_ledger = Mina_ledger.Root

    module type CONTEXT = sig
      include Mina_lib.CONTEXT

      val genesis_ledger : Mina_ledger.Ledger.t Lazy.t
    end

    type network_info =
      { networking : Mina_networking.t; network_peer : Peer.t }

    type test_state =
      { name : string
      ; network_info1 : network_info
      ; network_info2 : network_info
      ; staking_epoch_ledger :
          Consensus.Data.Local_state.Snapshot.Ledger_snapshot.t
      ; next_epoch_ledger :
          Consensus.Data.Local_state.Snapshot.Ledger_snapshot.t
      ; cleanup : unit -> unit
      }

    exception Sync_timeout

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

    (* Upper limit, in minutes, for one epoch-ledger-sync test.

       This limit protects against a test that never completes; it is not a
       measurement of how fast the test must be. When the test runs on a quiet
       machine it takes about 100 s, the same as its siblings.

       The old limit of 5 min was too small for a loaded machine. In CI these
       tests run under [dune runtest src/lib], which starts up to 32 test
       binaries at the same time, and the first pass is further slowed by
       bisect_ppx instrumentation. The first test of the module then measured
       253 s to over 300 s on nightly builds 1646 to 1652, against a 300 s
       limit, and went red whenever the retry pass was also loaded.

       A larger limit costs nothing when the test is healthy, because the timer
       is only read if the test has not finished. *)
    let default_timeout_min = 15.0

    let dir_prefix = "sync_test_data"

    let genesis_constants = Genesis_constants.For_unit_tests.t

    let constraint_constants =
      Genesis_constants.For_unit_tests.Constraint_constants.t

    let make_dirname s =
      let open Core in
      let uuid = Uuid_unix.create () |> Uuid.to_string in
      dir_prefix ^/ sprintf "%s_%s" s uuid

    let make_context () : (module CONTEXT) Deferred.t =
      let%bind precomputed_values =
        let runtime_config : Runtime_config.t =
          { daemon = None
          ; genesis = None
          ; proof = None
          ; ledger =
              Some
                { base = Named "test"
                ; num_accounts = None
                ; balances = []
                ; hash = None
                ; s3_data_hash = None
                ; name = None
                ; add_genesis_winner = None
                }
          ; epoch_data = None
          }
        in
        match%map
          Genesis_ledger_helper.init_from_config_file
            ~genesis_dir:(make_dirname "genesis_dir")
            ~constraint_constants ~genesis_constants ~logger
            ~proof_level:No_check runtime_config ~cli_proof_level:None
        with
        | Ok precomputed_values ->
            precomputed_values
        | Error err ->
            failwithf "Could not create precomputed values: %s"
              (Error.to_string_hum err) ()
      in
      let constraint_constants = precomputed_values.constraint_constants in
      let consensus_constants =
        let genesis_constants = Genesis_constants.For_unit_tests.t in
        Consensus.Constants.create ~constraint_constants
          ~protocol_constants:genesis_constants.protocol
      in
      let%bind trust_system =
        Trust_system.create (make_dirname "trust_system")
      in
      let time_controller = Block_time.Controller.basic ~logger in
      let module Context = struct
        let logger = logger

        let constraint_constants = constraint_constants

        let consensus_constants = consensus_constants

        let precomputed_values = precomputed_values

        let trust_system = trust_system

        let time_controller = time_controller

        let commit_id = "not specified for unit test"

        let vrf_poll_interval =
          Mina_compile_config.For_unit_tests.t.vrf_poll_interval

        let zkapp_cmd_limit =
          ref Mina_compile_config.For_unit_tests.t.zkapp_cmd_limit

        let compaction_interval =
          Mina_compile_config.For_unit_tests.t.compaction_interval

        let ledger_sync_config =
          Syncable_ledger.create_config
            ~compile_config:Mina_compile_config.For_unit_tests.t
            ~max_subtree_depth:None ~default_subtree_depth:None ()
      end in
      let genesis_ledger = Genesis_ledger.for_unit_tests in
      let genesis_epoch_data = None in
      let genesis_state_hash = Quickcheck.random_value Ledger_hash.gen in
      let consensus_local_state =
        Consensus.Data.Local_state.create
          ~context:(module Context)
          ~genesis_ledger ~genesis_epoch_data
          ~epoch_ledger_location:(make_dirname "epoch_ledger")
          ~genesis_state_hash ~epoch_ledger_backing_type:Stable_db
          (Signature_lib.Public_key.Compressed.Set.of_list [])
      in
      let module Context = struct
        include Context

        let genesis_ledger = Genesis_ledger.Packed.t genesis_ledger

        let consensus_local_state = consensus_local_state

        let proof_cache_db = Proof_cache_tag.For_tests.create_db ()

        let signature_kind = Mina_signature_kind.Testnet
      end in
      return (module Context : CONTEXT)

    let pids = Child_processes.Termination.create_pid_table ()

    let make_verifier (module Context : CONTEXT) =
      let open Context in
      Verifier.For_tests.default ~constraint_constants ~logger
        ~proof_level:precomputed_values.proof_level ~pids
        ~conf_dir:(Some (make_dirname "verifier"))
        ()

    let make_empty_ledger ~backing_type (module Context : CONTEXT) :
        Genesis_ledger.Packed.t =
      ( module Genesis_ledger.Make (struct
        include Test_genesis_ledger

        let directory = `New backing_type

        let depth = constraint_constants.ledger_depth

        let logger = Context.logger
      end) )

    let make_empty_root_ledger ~backing_type (module Context : CONTEXT) =
      Root_ledger.create_temporary ~logger ~backing_type
        ~depth:Context.precomputed_values.constraint_constants.ledger_depth ()

    (* [instance] and [test_number] are used to make ports distinct
       among tests
    *)
    let make_mina_network ~context:(module Context : CONTEXT) ~name ~instance
        ~test_number ~libp2p_keypair_str ~initial_peers =
      let open Context in
      let frontier_broadcast_pipe_r, frontier_broadcast_pipe_w =
        Broadcast_pipe.create None
      in
      let producer_transition_reader, _producer_transition_writer =
        Strict_pipe.create Synchronous
      in
      let precomputed_values = Context.precomputed_values in
      let time_controller = Block_time.Controller.basic ~logger in
      let on_remote_push () = Deferred.unit in
      let%bind verifier = make_verifier (module Context) in
      let block_reader, block_sink =
        let on_push () = Deferred.unit in
        Transition_handler.Block_sink.create
          { logger
          ; slot_duration_ms =
              precomputed_values.consensus_constants.slot_duration_ms
          ; on_push
          ; log_gossip_heard = false
          ; time_controller
          ; consensus_constants
          ; genesis_constants = precomputed_values.genesis_constants
          ; constraint_constants
          }
      in
      let _transaction_pool, tx_remote_sink, _tx_local_sink =
        let config =
          Network_pool.Transaction_pool.Resource_pool.make_config ~verifier
            ~trust_system
            ~pool_max_size:precomputed_values.genesis_constants.txpool_max_size
            ~genesis_constants:precomputed_values.genesis_constants
            ~slot_tx_end:None
            ~proof_cache_db:(Proof_cache_tag.For_tests.create_db ())
            ~vk_cache_db:(Zkapp_vk_cache_tag.For_tests.create_db ())
            ~signature_kind:Testnet
        in
        Network_pool.Transaction_pool.create ~config ~constraint_constants
          ~consensus_constants ~time_controller ~logger
          ~frontier_broadcast_pipe:frontier_broadcast_pipe_r ~on_remote_push
          ~log_gossip_heard:false
          ~block_window_duration:
            ( Time.Span.of_ms
            @@ Float.of_int
                 precomputed_values.genesis_constants.protocol
                   .block_window_duration_ms )
      in
      let snark_remote_sink, snark_pool =
        let config =
          Network_pool.Snark_pool.Resource_pool.make_config ~verifier
            ~trust_system
            ~disk_location:(make_dirname "snark_pool_config")
            ~proof_cache_db:(Proof_cache_tag.For_tests.create_db ())
        in
        let snark_pool, snark_remote_sink, _snark_local_sink =
          Network_pool.Snark_pool.create ~config ~constraint_constants
            ~consensus_constants ~time_controller ~logger
            ~frontier_broadcast_pipe:frontier_broadcast_pipe_r ~on_remote_push
            ~log_gossip_heard:false
            ~block_window_duration:
              ( Time.Span.of_ms
              @@ Float.of_int
                   precomputed_values.genesis_constants.protocol
                     .block_window_duration_ms )
        in
        (snark_remote_sink, snark_pool)
      in
      let sinks = (block_sink, tx_remote_sink, snark_remote_sink) in
      let genesis_ledger_hash =
        Mina_ledger.Ledger.merkle_root (Lazy.force genesis_ledger)
      in
      let is_seed = instance = 0 in
      let libp2p_keypair =
        Mina_net2.Keypair.of_string libp2p_keypair_str |> Or_error.ok_exn
      in
      let libp2p_port =
        Cli_lib.Flag.Port.default_libp2p + instance + (test_number * 2)
      in
      let creatable_gossip_net =
        let chain_id = "dummy_chain_id" in
        let conf_dir = make_dirname "libp2p" in
        let mina_net_location = Filename.concat conf_dir "mina_net2" in
        let seed_peer_list_url = None in
        let addrs_and_ports =
          let external_ip = Core.Unix.Inet_addr.localhost in
          let bind_ip = Core.Unix.Inet_addr.of_string "0.0.0.0" in
          let client_port =
            Cli_lib.Flag.Port.default_client - instance - (test_number * 2)
          in
          ( { external_ip; bind_ip; peer = None; client_port; libp2p_port }
            : Node_addrs_and_ports.t )
        in
        let pubsub_v1 =
          (* TODO after introducing Bitswap-based block retrieval,
             use definition in Mina_cli_entrypoint
          *)
          Gossip_net.Libp2p.N
        in
        let pubsub_v0 = Cli_lib.Default.pubsub_v0 in
        let gossip_net_params : Gossip_net.Libp2p.Config.t =
          { timeout = Time.Span.of_sec 3.
          ; logger
          ; mina_net_location
          ; chain_id
          ; unsafe_no_trust_ip = false
          ; seed_peer_list_url
          ; initial_peers
          ; addrs_and_ports
          ; metrics_port = None
          ; trust_system
          ; flooding = false
          ; direct_peers = []
          ; peer_protection_ratio = 0.2
          ; peer_exchange = false
          ; min_connections = Cli_lib.Default.min_connections
          ; max_connections = Cli_lib.Default.max_connections
          ; validation_queue_size = Cli_lib.Default.validation_queue_size
          ; isolate = false
          ; keypair = Some libp2p_keypair
          ; all_peers_seen_metric = false
          ; known_private_ip_nets = []
          ; time_controller
          ; pubsub_v1
          ; pubsub_v0
          }
        in
        Mina_networking.Gossip_net.(
          Any.Creatable
            ( (module Libp2p)
            , Libp2p.create ~allow_multiple_instances:true ~pids
                gossip_net_params ))
      in
      let log_gossip_heard : Mina_networking.Config.log_gossip_heard =
        { snark_pool_diff = false
        ; transaction_pool_diff = false
        ; new_state = false
        }
      in
      let config : Mina_networking.Config.t =
        { genesis_ledger_hash; creatable_gossip_net; is_seed; log_gossip_heard }
      in
      let rpc_error name _ =
        return
        @@ Or_error.error_string (sprintf "Error for unimplemented RPC %s" name)
      in
      let%bind (mina_networking : Mina_networking.t) =
        Mina_networking.create
          (module Context)
          config ~sinks
          ~get_transition_frontier:(fun () ->
            Broadcast_pipe.Reader.peek frontier_broadcast_pipe_r )
          ~get_snark_pool:(fun () -> Some snark_pool)
          ~get_node_status:(rpc_error "get_node_status")
          ~snark_job_state:(fun () -> None)
      in
      (* create transition frontier *)
      let tr_tm0 = Unix.gettimeofday () in
      let _valid_transitions, initialization_finish_signal, _stop =
        let notify_online () = Deferred.unit in
        let most_recent_valid_block_reader, most_recent_valid_block_writer =
          Broadcast_pipe.create
            ( Mina_block.genesis_header ~precomputed_values
            |> Mina_block.Validation.reset_frontier_dependencies_validation
            |> Mina_block.Validation.reset_staged_ledger_diff_validation )
        in
        let get_current_frontier () =
          Broadcast_pipe.Reader.peek frontier_broadcast_pipe_r
        in
        let get_most_recent_valid_block () =
          Broadcast_pipe.Reader.peek most_recent_valid_block_reader
        in
        (* we're going to set and sync the epoch ledgers in the test
           so router should not do a sync
        *)
        Transition_router.run ~sync_local_state:false ~cache_exceptions:true
          ~context:(module Context)
          ~trust_system ~verifier ~network:mina_networking
          ~is_seed:config.is_seed ~is_demo_mode:false ~time_controller
          ~consensus_local_state
          ~persistent_root_location:(make_dirname "persistent_root_location")
          ~persistent_frontier_location:
            (make_dirname "persistent_frontier_location")
          ~get_current_frontier
          ~frontier_broadcast_writer:frontier_broadcast_pipe_w
          ~get_completed_work:(Fn.const None)
          ~network_transition_reader:block_reader ~producer_transition_reader
          ~get_most_recent_valid_block ~most_recent_valid_block_writer
          ~notify_online ?transaction_pool_proxy:None ~ledger_backing:Stable_db
          ~bootstrap_status:(Bootstrap_status.create ())
          ()
      in
      let%bind () = Ivar.read initialization_finish_signal in
      let tr_tm1 = Unix.gettimeofday () in
      [%log debug] "(%s) Time to start transition router: %0.02f" name
        (tr_tm1 -. tr_tm0) ;
      let network_peer =
        let peer_id = Mina_net2.Keypair.to_peer_id libp2p_keypair in
        Peer.create Core.Unix.Inet_addr.localhost ~libp2p_port ~peer_id
      in
      return { networking = mina_networking; network_peer }

    let setup_test ?(timeout_min = default_timeout_min)
        (module Context : CONTEXT) ~name ~staking_epoch_ledger
        ~next_epoch_ledger ~test_number =
      let%bind fresh_trust_system =
        Trust_system.create (make_dirname "trust_system")
      in
      let open Context in
      let module Context2 = struct
        include Context

        let trust_system = fresh_trust_system
      end in
      let test_finished = ref false in
      let cleanup () = test_finished := true in
      (* set timeout so CI doesn't run forever *)
      don't_wait_for
        (let%map () = after (Time.Span.of_min timeout_min) in
         if not !test_finished then (cleanup () ; raise Sync_timeout) ) ;
      let net_info1_tm0 = Unix.gettimeofday () in
      let%bind network_info1 =
        make_mina_network ~name
          ~context:(module Context)
          ~instance:0 ~test_number
          ~libp2p_keypair_str:
            "CAESQFzI5/57gycQ1qumCq00OFo60LArXgbrgV0b5P8tNiSujUZT5Psc+74luHmSSf7kVIZ7w0YObC//UVXPCOgeh4o=,CAESII1GU+T7HPu+Jbh5kkn+5FSGe8NGDmwv/1FVzwjoHoeK,12D3KooWKKqrPfHi4PNkWms5Z9oANjRftE5vueTmkt4rpz9sXM69"
          ~initial_peers:[]
      in
      let net_info1_tm1 = Unix.gettimeofday () in
      [%log debug] "(%s) Time to create network 1: %0.02f" name
        (net_info1_tm1 -. net_info1_tm0) ;
      let staking_epoch_snapshot =
        Consensus.Data.Local_state.For_tests.snapshot_of_ledger
          staking_epoch_ledger
      in
      let next_epoch_snapshot =
        Consensus.Data.Local_state.For_tests.snapshot_of_ledger
          next_epoch_ledger
      in
      (* store snapshots in local state *)
      Consensus.Data.Local_state.For_tests.set_snapshot consensus_local_state
        Staking_epoch_snapshot staking_epoch_snapshot ;
      Consensus.Data.Local_state.For_tests.set_snapshot consensus_local_state
        Next_epoch_snapshot next_epoch_snapshot ;
      let net_info2_tm0 = Unix.gettimeofday () in
      let%map network_info2 =
        make_mina_network ~name ~instance:1 ~test_number
          ~context:(module Context2)
          ~libp2p_keypair_str:
            "CAESQMHCQMQDqPKTFLAjZWwA3vvbkzMJZiVrjvte+bDfUvEeRhjvhsa9IfuFDEmJ721drMJ5cEWAmVmrQYfretz9MUQ=,CAESIEYY74bGvSH7hQxJie9tXazCeXBFgJlZq0GH63rc/TFE,12D3KooWEXzm5pMj1DQqNz6bpMRdJa55bytbawkuHVNhGR3XuTpw"
          ~initial_peers:
            [ Mina_net2.Multiaddr.of_peer network_info1.network_peer ]
      in
      let net_info2_tm1 = Unix.gettimeofday () in
      [%log debug] "(%s) Time to create network 2: %0.02f" name
        (net_info2_tm1 -. net_info2_tm0) ;
      { name
      ; network_info1
      ; network_info2
      ; staking_epoch_ledger
      ; next_epoch_ledger
      ; cleanup
      }

    let both_ledgers_sync_successfully ~backing_type ~starting_accounts
        (module Context : CONTEXT) (test : test_state) =
      let open Context in
      let make_sync_ledger () =
        let root_ledger =
          make_empty_root_ledger ~backing_type (module Context)
        in
        let casted = Root_ledger.as_unmasked root_ledger in
        List.iter starting_accounts ~f:(fun (acct : Account.t) ->
            let acct_id =
              Account_id.create
                (Mina_base.Account.public_key acct)
                Token_id.default
            in
            match
              Mina_ledger.Ledger.Any_ledger.M.get_or_create_account casted
                acct_id acct
            with
            | Ok _ ->
                ()
            | Error _ ->
                failwith "Could not add starting account" ) ;
        let sync_ledger =
          Mina_ledger.Sync_ledger.Root.create
            ~context:(module Context)
            ~trust_system:Context.trust_system root_ledger
        in
        let query_reader =
          Mina_ledger.Sync_ledger.Root.query_reader sync_ledger
        in
        let answer_writer =
          Mina_ledger.Sync_ledger.Root.answer_writer sync_ledger
        in
        (*
        (* setup a proxy response pipe so we can inspect the messages from our test *)
        let proxy_answer_reader, proxy_answer_writer =
          Linear_pipe.create ()
        in
        don't_wait_for (
          Linear_pipe.Reader.iter proxy_answer_reader ~f:(fun answer ->
            if Option.is_none response && is_genesis_state_hash
            ( match response with
              | None when genesis_state_hash ->
            )
            Linear_pipe.write proxy_response_writer response)
        *)
        Mina_networking.glue_sync_ledger test.network_info2.networking
          ~preferred:[ test.network_info1.network_peer ]
          ~target:(Mina_ledger.Sync_ledger.Root.target sync_ledger)
          query_reader answer_writer ;
        sync_ledger
      in
      let staking_ledger_root =
        Consensus.Data.Local_state.Snapshot.Ledger_snapshot.merkle_root
          test.staking_epoch_ledger
      in
      let next_epoch_ledger_root =
        Consensus.Data.Local_state.Snapshot.Ledger_snapshot.merkle_root
          test.next_epoch_ledger
      in
      (* sync current staking ledger *)
      let sync_ledger1_tm0 = Unix.gettimeofday () in
      let sync_ledger1 = make_sync_ledger () in
      let%bind () =
        match%map
          Mina_ledger.Sync_ledger.Root.fetch sync_ledger1 staking_ledger_root
            ~data:() ~equal:(fun () () -> true)
        with
        | `Ok ledger ->
            let sync_ledger1_tm1 = Unix.gettimeofday () in
            [%log debug] "(%s) Time to sync ledger 1: %0.02f" test.name
              (sync_ledger1_tm1 -. sync_ledger1_tm0) ;
            let ledger_root = Root_ledger.merkle_root ledger in
            assert (Ledger_hash.equal ledger_root staking_ledger_root) ;
            [%log debug] "Synced current epoch ledger successfully"
        | `Target_changed _ ->
            failwith "Target changed when getting staking ledger"
      in
      (* sync next staking ledger *)
      let sync_ledger2_tm0 = Unix.gettimeofday () in
      let sync_ledger2 = make_sync_ledger () in
      match%bind
        Mina_ledger.Sync_ledger.Root.fetch sync_ledger2 next_epoch_ledger_root
          ~data:() ~equal:(fun () () -> true)
      with
      | `Ok ledger ->
          let sync_ledger2_tm1 = Unix.gettimeofday () in
          [%log debug] "(%s) Time to sync ledger 2: %0.02f" test.name
            (sync_ledger2_tm1 -. sync_ledger2_tm0) ;
          test.cleanup () ;
          let ledger_root = Root_ledger.merkle_root ledger in
          assert (Ledger_hash.equal ledger_root next_epoch_ledger_root) ;
          [%log debug] "Synced next epoch ledger, sync test succeeded" ;
          Deferred.unit
      | `Target_changed _ ->
          test.cleanup () ;
          failwith "Target changed when getting next epoch ledger"

    let cannot_sync_staking_ledger (test : test_state) =
      let staking_ledger_root =
        Consensus.Data.Local_state.Snapshot.Ledger_snapshot.merkle_root
          test.staking_epoch_ledger
      in
      let%map response =
        Mina_networking.query_peer test.network_info2.networking
          test.network_info1.network_peer.peer_id
          Mina_networking.Rpcs.Answer_sync_ledger_query
          (staking_ledger_root, Num_accounts)
      in
      match response with
      | Connected { data = Ok (Error err); _ } ->
          if
            not
              (String.is_substring (Error.to_string_hum err)
                 ~substring:"Refusing to answer sync ledger query" )
          then
            failwithf "unexpected error returned from sync ledger RPC: %s"
              (Error.to_string_hum err) ()
      | Connected { data = Ok (Ok _); _ } ->
          failwith "unexpected successful RPC response"
      | Connected { data = Error err; _ } ->
          failwithf "unexpected RPC failure: %s" (Error.to_string_hum err) ()
      | Failed_to_connect err ->
          failwithf "unexpected connection failure: %s"
            (Error.to_string_hum err) ()

    let make_genesis_ledger ~backing_type (module Context : CONTEXT)
        (accounts : Account.t list) =
      let ledger = make_empty_ledger ~backing_type (module Context) in
      let ledger_inner = Lazy.force @@ Genesis_ledger.Packed.t ledger in
      List.iter accounts ~f:(fun acct ->
          let acct_id =
            Account_id.create
              (Mina_base.Account.public_key acct)
              Token_id.default
          in
          match
            Mina_ledger.Ledger.get_or_create_account ledger_inner acct_id acct
          with
          | Ok _ ->
              ()
          | Error _ ->
              failwith "Could not add account" ) ;
      Consensus.Data.Local_state.Snapshot.Ledger_snapshot.Genesis_epoch_ledger
        ledger

    let make_db_ledger (module Context : CONTEXT) ~backing_type
        (accounts : Account.t list) =
      let root_ledger = make_empty_root_ledger ~backing_type (module Context) in
      let casted = Root_ledger.as_unmasked root_ledger in
      List.iter accounts ~f:(fun acct ->
          let acct_id =
            Account_id.create
              (Mina_base.Account.public_key acct)
              Token_id.default
          in
          match
            Mina_ledger.Ledger.Any_ledger.M.get_or_create_account casted acct_id
              acct
          with
          | Ok _ ->
              ()
          | Error _ ->
              failwith "Could not add account" ) ;
      Consensus.Data.Local_state.Snapshot.Ledger_snapshot.Ledger_root
        root_ledger

    let test_accounts =
      Quickcheck.(random_value @@ Generator.list_with_length 20 Account.gen)

    let test_sync_current_next_staking_to_empty_ledger ~backing_type () =
      let%bind (module Context) = make_context () in
      let staking_epoch_ledger =
        make_db_ledger ~backing_type
          (module Context)
          (List.take test_accounts 10)
      in
      let next_epoch_ledger =
        make_db_ledger ~backing_type
          (module Context)
          (List.take test_accounts 20)
      in
      setup_test ~name:"sync to empty ledgers" ~test_number:1
        (module Context)
        ~staking_epoch_ledger ~next_epoch_ledger
      >>= both_ledgers_sync_successfully ~backing_type
            (module Context)
            ~starting_accounts:[]

    let%test_unit "Sync current, next staking ledgers to empty ledgers, backed \
                   with stable db" =
      Async.Thread_safe.block_on_async_exn
        (test_sync_current_next_staking_to_empty_ledger ~backing_type:Stable_db)

    let%test_unit "Sync current, next staking ledgers to empty ledgers, backed \
                   with converting db" =
      Async.Thread_safe.block_on_async_exn
        (test_sync_current_next_staking_to_empty_ledger
           ~backing_type:
             (Converting_db (Mina_numbers.Global_slot_since_genesis.random ())) )

    let test_sync_current_next_staking_to_nonempty_ledger ~backing_type () =
      let%bind (module Context) = make_context () in
      let staking_epoch_ledger =
        make_db_ledger ~backing_type
          (module Context)
          (List.take test_accounts 10)
      in
      let next_epoch_ledger =
        make_db_ledger ~backing_type
          (module Context)
          (List.take test_accounts 20)
      in
      (* we make sure the starting ledger is contained
         in the target ledgers
         possible bug: if the starting ledger is disjoint from
         the ledger to sync to, see issue #12170
      *)
      let starting_accounts = List.take test_accounts 8 in
      setup_test ~name:"sync to nonempty ledgers" ~test_number:2
        (module Context)
        ~staking_epoch_ledger ~next_epoch_ledger
      >>= both_ledgers_sync_successfully
            (module Context)
            ~starting_accounts ~backing_type

    let%test_unit "Sync current, next staking ledgers to nonempty ledgers, \
                   backed with stable db" =
      Async.Thread_safe.block_on_async_exn
        (test_sync_current_next_staking_to_nonempty_ledger
           ~backing_type:Stable_db )

    let%test_unit "Sync current, next staking ledgers to nonempty ledgers, \
                   backed with converting db" =
      Async.Thread_safe.block_on_async_exn
        (test_sync_current_next_staking_to_nonempty_ledger
           ~backing_type:
             (Converting_db (Mina_numbers.Global_slot_since_genesis.random ())) )

    (* A `fetch` to sync a genesis ledger will just loop, because `get_ledger_by_hash`
       returns None for genesis ledgers

       In the consensus code, we don't call `fetch` if the requested hash is the
       genesis ledger hash, so such looping should not occur

       In the tests here, we send a single `Answer_sync_ledger_query` RPC to determine
       that the other peer will not serve us a genesis ledger.
    *)
    let%test_unit "Sync genesis ledgers to empty ledgers, should fail" =
      Async.Thread_safe.block_on_async_exn (fun () ->
          let%bind (module Context) = make_context () in
          let staking_epoch_ledger =
            make_genesis_ledger ~backing_type:Stable_db
              (module Context)
              (List.take test_accounts 10)
          in
          let next_epoch_ledger = staking_epoch_ledger in
          setup_test ~name:"fail to sync genesis ledgers" ~test_number:3
            (module Context)
            ~staking_epoch_ledger ~next_epoch_ledger
          >>= cannot_sync_staking_ledger )

    (* A sync whose target changes while it still has more queries outstanding
       for the old target than [glue_sync_ledger] keeps in flight, none of
       which any peer can answer, must still get the new target's queries
       answered, and promptly: that peers failed the old target's queries
       must not keep them from being asked the new target's. Nor may queries
       for the old target that are read after the change undo it. *)
    let retarget_past_unanswerable_queries (module Context : CONTEXT)
        (test : test_state) =
      let open Context in
      let query_reader, query_writer = Linear_pipe.create () in
      let answer_reader, answer_writer = Linear_pipe.create () in
      let stale_root = Quickcheck.random_value Ledger_hash.gen in
      let target, target_writer = Broadcast_pipe.create (Some stale_root) in
      Mina_networking.glue_sync_ledger test.network_info2.networking
        ~preferred:[ test.network_info1.network_peer ]
        ~target query_reader answer_writer ;
      let write_stale_queries n =
        List.init n ~f:(fun i ->
            ( stale_root
            , Syncable_ledger.Query.What_contents
                (Mina_ledger.Ledger.Addr.of_int_exn
                   ~ledger_depth:constraint_constants.ledger_depth i ) ) )
        |> List.iter ~f:(Linear_pipe.write_without_pushback query_writer)
      in
      write_stale_queries 500 ;
      let target_root =
        Consensus.Data.Local_state.Snapshot.Ledger_snapshot.merkle_root
          test.next_epoch_ledger
      in
      (* Give the downloader time to try the peer on the old target's queries,
         and to have them fail, before retargeting. *)
      let%bind () = after (Time.Span.of_sec 5.) in
      don't_wait_for
        (Broadcast_pipe.Writer.write target_writer (Some target_root)) ;
      Linear_pipe.write_without_pushback query_writer
        (target_root, Syncable_ledger.Query.Num_accounts) ;
      write_stale_queries 10 ;
      let%map answer =
        Clock.with_timeout (Time.Span.of_sec 15.)
          (Linear_pipe.read answer_reader)
      in
      Linear_pipe.close query_writer ;
      Broadcast_pipe.Writer.close target_writer ;
      test.cleanup () ;
      match answer with
      | `Result (`Ok (root, Syncable_ledger.Query.Num_accounts, _)) ->
          assert (Ledger_hash.equal root target_root)
      | `Result (`Ok _) ->
          failwith "answer to a query other than the new target's Num_accounts"
      | `Result `Eof ->
          failwith "answer pipe closed"
      | `Timeout ->
          failwith "new target's query was not answered after retargeting"

    let%test_unit "Sync retargets past unanswerable queries for the old target"
        =
      Async.Thread_safe.block_on_async_exn (fun () ->
          let%bind (module Context) = make_context () in
          let staking_epoch_ledger =
            make_db_ledger ~backing_type:Stable_db
              (module Context)
              (List.take test_accounts 10)
          in
          let next_epoch_ledger =
            make_db_ledger ~backing_type:Stable_db
              (module Context)
              (List.take test_accounts 20)
          in
          setup_test ~name:"retarget past unanswerable queries" ~test_number:4
            (module Context)
            ~staking_epoch_ledger ~next_epoch_ledger
          >>= retarget_past_unanswerable_queries (module Context) )
  end )
