(* Brings up an archive database restored from the network's latest public
   dump, two rosetta instances, an archive node and a daemon that joins the
   network. Every service comes from [Mina_automation]. *)

open Core
open Async
open Mina_automation
module Network = Rosetta_load.Network
module Progress = Rosetta_load.Progress

module Config = struct
  type t =
    { network : Network.t
    ; repo_root : string
    ; workdir : string
    ; artifacts_dir : string
    ; postgres_uri : Uri.t
          (** an existing, empty database; the caller sets up the server *)
    ; archive_dump : [ `Latest | `None | `File of string ]
    ; graphql_port : int
    ; client_port : int
    ; archive_port : int
    ; rosetta_port : int
    ; rosetta_offline_port : int
    ; log_level : string
    }

  let genesis_config t =
    t.repo_root ^/ "genesis_ledgers" ^/ Network.to_string t.network ^ ".json"

  let seed_list t =
    sprintf "https://storage.googleapis.com/seed-lists/%s_seeds.txt"
      (Network.to_string t.network)

  let log t name = t.artifacts_dir ^/ name

  let graphql_uri t =
    Uri.make ~scheme:"http" ~host:"127.0.0.1" ~port:t.graphql_port
      ~path:"/graphql" ()

  let connection t = Psql.Conn_str (Uri.to_string t.postgres_uri)
end

type service = { name : string; process : Process.t; log_file : string }

type t =
  { config : Config.t
  ; dirs : Daemon.Config.ConfigDirs.t
  ; mutable services : service list
  ; mutable daemon : Daemon.t option
  ; mutable torn_down : bool
  }

let services_named t ~prefix =
  List.filter t.services ~f:(fun s -> String.is_prefix s.name ~prefix)

(* Registers [process] as a service whose output goes to its own log file. *)
let add_service t ~name process =
  let log_file = Config.log t.config (name ^ ".log") in
  Progress.printf "started %s (pid %d, log: %s)" name
    (Pid.to_int (Process.pid process))
    log_file ;
  Utils.log_output_to_file process ~log_file ;
  t.services <- { name; process; log_file } :: t.services

let prepare_database (config : Config.t) =
  Archive_db.prepare ~postgres_uri:config.postgres_uri
    ~source:
      ( match config.archive_dump with
      | `None ->
          `Schema
      | `File file ->
          `Dump file
      | `Latest ->
          (* the newest dump of the last five days *)
          `Latest_public_dump (Network.to_string config.network, 4) )
    ~workdir:config.workdir
    ~log_file:(Config.log config "dump-restore.log")

(* Every service runs until teardown, so one that has exited has failed. Checked
   for all of them, not just the daemon: rosetta exits at startup on a bad
   setting, and the sync wait would otherwise run out its whole timeout. *)
let exited_service t =
  List.find (List.rev t.services) ~f:(fun s -> not (Utils.is_running s.process))

let start_rosettas t =
  let config = t.config in
  Deferred.List.iter
    [ ("rosetta", config.rosetta_port)
    ; ("rosetta-offline", config.rosetta_offline_port)
    ]
    ~f:(fun (name, port) ->
      let%map rosetta =
        Rosetta.start
          (Rosetta.of_config
             (Rosetta.Config.create ~log_level:config.log_level
                ~archive_uri:config.postgres_uri
                ~graphql_uri:(Config.graphql_uri config)
                ~port () ) )
      in
      add_service t ~name rosetta.process )

let start_archive t =
  let config = t.config in
  let%map archive =
    Archive.start
      (Archive.of_config
         (Archive.Config.without_config_file ~log_level:config.log_level
            ~postgres_uri:(Uri.to_string config.postgres_uri)
            ~server_port:config.archive_port () ) )
  in
  add_service t ~name:"archive" archive.process

let daemon_config t =
  Daemon.Config.of_dirs ~dirs:t.dirs ~client_port:t.config.client_port
    ~rest_port:t.config.graphql_port ()

(* The daemon's libp2p keypair, made before any service starts, so a failure
   leaves nothing running and its output is in an artifact. *)
let generate_keys t =
  Daemon.Config.generate_keys_logged (daemon_config t)
    ~log_file:(Config.log t.config "libp2p-keypair.log")

(* The seed list is fetched here rather than with --peer-list-url: the daemon's
   own HTTPS client has no retry, and one connect timeout to the bucket ends
   it. *)
let start_daemon t =
  let config = t.config in
  let open Deferred.Or_error.Let_syntax in
  let peers = config.workdir ^/ "peers.txt" in
  let%bind _ =
    Deferred.Or_error.try_with (fun () ->
        Utils.wget ~url:(Config.seed_list config) ~target:peers )
    |> Deferred.Or_error.tag ~tag:"seed list"
  in
  let daemon = Daemon.of_config (daemon_config t) in
  let%map process =
    Deferred.ok
      (Daemon.start daemon ~seed:false ~demo_mode:false ~external_ip:None
         ~config_files:[ Config.genesis_config config ]
         ~peer_list_file:peers ~archive_address:config.archive_port
         ~log_level:config.log_level )
  in
  t.daemon <- Some daemon ;
  add_service t ~name:"daemon" process.process

let start_services t =
  let open Deferred.Or_error.Let_syntax in
  let%bind () = Deferred.ok (start_rosettas t) in
  let%bind () = Deferred.ok (start_archive t) in
  let%bind () = start_daemon t in
  let%bind () = Deferred.ok (after (Time.Span.of_sec 30.)) in
  match exited_service t with
  | None ->
      return ()
  | Some s ->
      Deferred.Or_error.errorf "%s exited during startup, see %s" s.name
        s.log_file

let create (config : Config.t) =
  let%bind () = Unix.mkdir ~p:() config.workdir in
  let%map () = Unix.mkdir ~p:() config.artifacts_dir in
  { config
  ; dirs = Daemon.Config.ConfigDirs.create ~root_path:config.workdir ()
  ; services = []
  ; daemon = None
  ; torn_down = false
  }

let setup t =
  let open Deferred.Or_error.Let_syntax in
  let%bind () = generate_keys t in
  let%bind () = prepare_database t.config in
  start_services t

let rosetta_client t =
  Rosetta_load.Endpoint.client
    ~rosetta:
      (Uri.make ~scheme:"http" ~host:"127.0.0.1" ~port:t.config.rosetta_port ())
    t.config.network

let wait_for_sync t ~timeout =
  Rosetta_load.Sync.wait (rosetta_client t) ~timeout ~abort:(fun () ->
      Option.map (exited_service t) ~f:(fun s ->
          sprintf "%s exited while syncing, see %s" s.name s.log_file ) )

(* RSS of the services under load: postgres summed over every visible process
   of that name (the server is not our child; in CI it is a container whose
   PID namespace the test shares), the others summed over their processes. *)
let memory t =
  let rss services () =
    let%map rss =
      Deferred.List.filter_map services ~f:(fun s ->
          Rosetta_load.Memory.rss_of_pid (Pid.to_int (Process.pid s.process)) )
    in
    Some (List.sum (module Float) rss ~f:Fn.id)
  in
  Rosetta_load.Memory.create
    [ ("postgres", fun () -> Rosetta_load.Memory.rss_of_name "postgres")
    ; ("archive", rss (services_named t ~prefix:"archive"))
    ; ("rosetta", rss (services_named t ~prefix:"rosetta"))
    ]

let collect_logs t =
  let config = t.config in
  let%bind status =
    match t.daemon with
    | None ->
        return "no daemon"
    | Some daemon ->
        Daemon.Client.status (Daemon.client daemon)
  in
  let%bind () =
    Writer.save (Config.log config "daemon-status.json") ~contents:status
  in
  (* Top-level logs only; the rest of the config dir is ledgers. *)
  let dest = Config.log config "mina-logs" in
  let%bind () = Unix.mkdir ~p:() dest in
  match%bind Monitor.try_with (fun () -> Sys.readdir t.dirs.conf) with
  | Error _ ->
      return ()
  | Ok files ->
      Deferred.Array.iter files ~f:(fun file ->
          if String.is_suffix file ~suffix:".log" then
            Process.run ~prog:"cp" ~args:[ t.dirs.conf ^/ file; dest ] ()
            |> Deferred.ignore_m
          else return () )

(* Stops every service; a second call does nothing. A daemon that does not
   answer its stop request within 30 s is terminated. *)
let teardown t =
  if t.torn_down then return ()
  else (
    t.torn_down <- true ;
    let%bind () =
      match
        ( t.daemon
        , List.find t.services ~f:(fun s -> String.equal s.name "daemon") )
      with
      | Some daemon, Some service when Utils.is_running service.process ->
          let%bind (_ : [ `Result of unit | `Timeout ]) =
            Clock.with_timeout (Time.Span.of_sec 30.)
              (Daemon.Client.stop_daemon (Daemon.client daemon))
          in
          Utils.terminate ~grace:(Time.Span.of_sec 30.) service.process
      | _ ->
          return ()
    in
    Deferred.List.iter t.services ~f:(fun s ->
        if Utils.is_running s.process then
          Progress.printf "stopping %s (pid %d)" s.name
            (Pid.to_int (Process.pid s.process)) ;
        Utils.terminate s.process ) )
