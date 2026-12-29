open Core
open Async
open Mina_net2

let%test_module "Mina network tests" =
  ( module struct
    let logger = Logger.null ()

    let pids = Child_processes.Termination.create_pid_table ()

    let setup_two_nodes network_id =
      let%bind a_tmp = Unix.mkdtemp "p2p_helper_test_a" in
      let%bind b_tmp = Unix.mkdtemp "p2p_helper_test_b" in
      let%bind c_tmp = Unix.mkdtemp "p2p_helper_test_c" in
      let%bind a =
        create ~all_peers_seen_metric:false
          ~logger:(Logger.extend logger [ ("name", `String "a") ])
          ~conf_dir:a_tmp ~pids ~on_peer_connected:Fn.ignore
          ~on_peer_disconnected:Fn.ignore ()
        >>| Or_error.ok_exn
      in
      let%bind b =
        create ~all_peers_seen_metric:false
          ~logger:(Logger.extend logger [ ("name", `String "b") ])
          ~conf_dir:b_tmp ~pids ~on_peer_connected:Fn.ignore
          ~on_peer_disconnected:Fn.ignore ()
        >>| Or_error.ok_exn
      in
      let%bind c =
        create ~all_peers_seen_metric:false
          ~logger:(Logger.extend logger [ ("name", `String "c") ])
          ~conf_dir:c_tmp ~pids ~on_peer_connected:Fn.ignore
          ~on_peer_disconnected:Fn.ignore ()
        >>| Or_error.ok_exn
      in
      let%bind kp_a = generate_random_keypair a in
      let%bind kp_b = generate_random_keypair b in
      let%bind kp_c = generate_random_keypair c in
      let maddrs = List.map [ "/ip4/127.0.0.1/tcp/0" ] ~f:Multiaddr.of_string in
      let%bind () =
        configure a ~external_maddr:(List.hd_exn maddrs) ~me:kp_a ~maddrs
          ~network_id ~peer_exchange:true ~peer_protection_ratio:0.2
          ~direct_peers:[] ~seed_peers:[] ~flooding:false ~metrics_port:None
          ~unsafe_no_trust_ip:true ~max_connections:50 ~min_connections:20
          ~validation_queue_size:150
          ~initial_gating_config:
            { trusted_peers = []; banned_peers = []; isolate = false }
          ~known_private_ip_nets:[ Core.Unix.Cidr.of_string "127.0.0.0/8" ]
          ~topic_config:[]
        >>| Or_error.ok_exn
      in
      let%bind raw_seed_peers = listening_addrs a >>| Or_error.ok_exn in
      let seed_peer =
        Printf.sprintf "%s/p2p/%s"
          (Multiaddr.to_string @@ List.hd_exn raw_seed_peers)
          (Keypair.to_peer_id kp_a)
        |> Multiaddr.of_string
      in
      [%log error]
        ~metadata:[ ("peer", `String (Multiaddr.to_string seed_peer)) ]
        "Seed_peer: $peer" ;
      let%bind () =
        configure b ~external_maddr:(List.hd_exn maddrs) ~me:kp_b ~maddrs
          ~network_id ~peer_exchange:true ~peer_protection_ratio:0.2
          ~direct_peers:[] ~seed_peers:[ seed_peer ] ~flooding:false
          ~min_connections:20 ~metrics_port:None ~unsafe_no_trust_ip:true
          ~max_connections:50 ~validation_queue_size:150
          ~initial_gating_config:
            { trusted_peers = []; banned_peers = []; isolate = false }
          ~known_private_ip_nets:[ Core.Unix.Cidr.of_string "127.0.0.0/8" ]
          ~topic_config:[]
        >>| Or_error.ok_exn
      and () =
        configure c ~external_maddr:(List.hd_exn maddrs) ~me:kp_c ~maddrs
          ~network_id ~peer_exchange:true ~peer_protection_ratio:0.2
          ~direct_peers:[] ~seed_peers:[ seed_peer ] ~flooding:false
          ~metrics_port:None ~unsafe_no_trust_ip:true ~max_connections:50
          ~min_connections:20 ~validation_queue_size:150
          ~initial_gating_config:
            { trusted_peers = []; banned_peers = []; isolate = false }
          ~known_private_ip_nets:[ Core.Unix.Cidr.of_string "127.0.0.0/8" ]
          ~topic_config:[]
        >>| Or_error.ok_exn
      in
      let%bind () = after (Time.Span.of_sec 10.) in
      let%bind b_advert = begin_advertising b in
      Or_error.ok_exn b_advert ;
      let%bind c_advert = begin_advertising c in
      Or_error.ok_exn c_advert ;
      (* Give the helpers time to announce and discover each other on localhost *)
      let%map () = after (Time.Span.of_sec 2.5) in
      let shutdown () =
        let%bind () = shutdown a in
        let%bind () = shutdown b in
        let%bind () = shutdown c in
        let%bind () = Mina_stdlib_unix.File_system.remove_dir a_tmp in
        let%bind () = Mina_stdlib_unix.File_system.remove_dir b_tmp in
        Mina_stdlib_unix.File_system.remove_dir c_tmp
      in
      (b, c, shutdown)

    let%test_unit "b_stream_c" =
      let () = Core.Backtrace.elide := false in
      let test_def () =
        let open Deferred.Let_syntax in
        let%bind b, c, shutdown = setup_two_nodes "test_stream" in
        let%bind b_peerid = me b >>| Keypair.to_peer_id in
        let handler_finished = Ivar.create () in
        let%bind () =
          open_protocol b ~on_handler_error:`Raise ~protocol:"read_bytes"
            (fun stream ->
              let r, w = Libp2p_stream.pipes stream in
              let rec go i =
                if i = 0 then return ()
                else
                  let%bind s =
                    match%map Pipe.read' ~max_queue_length:1 r with
                    | `Eof ->
                        failwith "Eof"
                    | `Ok q ->
                        Base.Queue.peek_exn q
                  in
                  let s' = ref s in
                  let j = ref i in
                  while not (String.is_empty !s') do
                    let t = Printf.sprintf "%d" !j in
                    if String.is_prefix ~prefix:t !s' then (
                      s' := String.drop_prefix !s' (String.length t) ;
                      j := !j - 1 )
                    else
                      failwith
                        (Printf.sprintf "Unexpected string %s not matches %d" s
                           !j )
                  done ;
                  go !j
              in
              go 1000
              >>| fun () ->
              Pipe.close w ;
              Ivar.fill handler_finished () )
          >>| Or_error.ok_exn
        in
        let%bind stream =
          open_stream c ~protocol:"read_bytes" ~peer:b_peerid
          >>| Or_error.ok_exn
        in
        let r, w = Libp2p_stream.pipes stream in
        let rec go2 i =
          if i = 0 then return ()
          else
            Pipe.write w (Bigstring.of_string (Printf.sprintf "%d" i))
            >>= fun () -> go2 (i - 1)
        in
        let%bind () = go2 1000 in
        Pipe.close w ;
        let%bind () = Ivar.read handler_finished in
        let%bind () = reset_stream c stream >>| Or_error.ok_exn in
        let%bind _msgs = Pipe.read_all r in
        shutdown ()
      in
      Async.Thread_safe.block_on_async_exn test_def

    let%test_unit "stream" =
      let () = Core.Backtrace.elide := false in
      let test_def () =
        let open Deferred.Let_syntax in
        let%bind bob, carol, shutdown = setup_two_nodes "test_stream" in
        let%bind bob_peerid = me bob >>| Keypair.to_peer_id in
        (* Ivar that gets resolved once Bob received a stream, fully read
           its contents, send the contents back on the same stream and
           closed the stream *)
        let handler_finished = Ivar.create () in
        let%bind () =
          open_protocol bob ~on_handler_error:`Raise ~protocol:"echo"
            (fun stream ->
              let r, w = Libp2p_stream.pipes stream in
              let%map () = Pipe.transfer r w ~f:Bigstring.of_string in
              Pipe.close w ;
              Ivar.fill_if_empty handler_finished () )
          |> Deferred.Or_error.ok_exn
        in
        (* Open a stream from Carol to Bob *)
        let%bind stream =
          open_stream carol ~protocol:"echo" ~peer:bob_peerid
          >>| Or_error.ok_exn
        in
        let r, w = Libp2p_stream.pipes stream in
        let testmsg =
          String.of_char_list @@ Sequence.to_list
          @@ Sequence.take
               (Quickcheck.random_sequence Quickcheck.Generator.char_print)
               40_000_000
        in
        (* Send test message from Carol to Bob and close the Carol's writing
            edge of the stream *)
        let%bind () = Pipe.write w (Bigstring.of_string testmsg) in
        Pipe.close w ;
        let handle_read tmsg = function
          | `Ok chunks ->
              let s =
                String.chop_prefix_exn tmsg
                  ~prefix:(Queue.to_list chunks |> String.concat)
              in
              if String.is_empty s then `Finished () else `Repeat s
          | `Eof ->
              failwith "didn't read the whole messages sent"
        in
        let%bind () =
          let open Deferred in
          choose
            [ choice
                (repeat_until_finished testmsg (fun tmsg ->
                     map (Pipe.read' r) ~f:(handle_read tmsg) ) )
                Fn.id
            ; choice
                (after @@ Time.Span.of_sec 200.)
                (fun _ -> failwith "timeout")
            ]
        in
        (* We reset stream to make `Pipe.transfer` on Bob's side to finish *)
        let%bind () = reset_stream carol stream >>| Or_error.ok_exn in
        (* Ensure Bob's stream handler gracefully finished *)
        let%bind () = Ivar.read handler_finished in
        let%bind () = close_protocol bob ~protocol:"echo" in
        shutdown ()
      in
      Async.Thread_safe.block_on_async_exn test_def

    let%test_unit "resetting streams releases them at the peer" =
      let () = Core.Backtrace.elide := false in
      let test_def () =
        let open Deferred.Let_syntax in
        let%bind bob, carol, shutdown = setup_two_nodes "test_stream_reset" in
        let%bind bob_peerid = me bob >>| Keypair.to_peer_id in
        (* Far more streams than a peer accepts at once for a single protocol
           from a single peer *)
        let num_streams = 300 in
        let handlers_finished = ref 0 in
        let all_handlers_finished = Ivar.create () in
        let%bind () =
          open_protocol bob ~on_handler_error:`Raise ~protocol:"echo"
            (fun stream ->
              let r, w = Libp2p_stream.pipes stream in
              let%map () = Pipe.transfer r w ~f:Bigstring.of_string in
              Pipe.close w ;
              incr handlers_finished ;
              if !handlers_finished = num_streams then
                Ivar.fill all_handlers_finished () )
          |> Deferred.Or_error.ok_exn
        in
        let%bind () =
          Deferred.List.iter (List.range 0 num_streams) ~f:(fun i ->
              let%bind stream =
                open_stream carol ~protocol:"echo" ~peer:bob_peerid
                >>| Or_error.ok_exn
              in
              let r, w = Libp2p_stream.pipes stream in
              let%bind () = Pipe.write w (Bigstring.of_string "ping") in
              let%bind () =
                match%map Pipe.read r with
                | `Ok _ ->
                    ()
                | `Eof ->
                    failwithf "Stream %d closed before it was answered" i ()
              in
              reset_stream carol stream >>| Or_error.ok_exn )
        in
        let%bind () =
          match%map
            Clock.with_timeout (Time.Span.of_sec 30.)
              (Ivar.read all_handlers_finished)
          with
          | `Result () ->
              ()
          | `Timeout ->
              failwithf "Only %d of %d streams were released at the peer"
                !handlers_finished num_streams ()
        in
        let%bind () = close_protocol bob ~protocol:"echo" in
        shutdown ()
      in
      Async.Thread_safe.block_on_async_exn test_def
  end )
