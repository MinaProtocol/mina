open Async
open Core
open Mina_automation

(**
 * Two archive processes write to one database at the same time, as in a
 * redundant archive deployment.
 *
 * Both processes load the same genesis ledger. Each account of that ledger has
 * zkApp state, and no two accounts have the same state, so each account needs
 * new rows in the tables that keep one row for each distinct content. The two
 * writers look up and insert those rows at the same time.
 *
 * The database must then be equal to a database that one process wrote: each
 * table has the same number of rows. A content that the two writers both
 * inserted makes the numbers different.
 *
 * The test has two cases:
 *
 * - the schema of [create_schema.sql]: the database is equal after the two
 *   writers;
 * - a database from before the migration, which has no constraint on the
 *   content: the two writers can each insert a row for one content, and the
 *   database is equal after [upgrade.sql].
 *)

type t = Mina_automation_fixture.Archive.before_bootstrap

module Json_layout = Runtime_config.Json_layout

let num_accounts = 1000

(* The time that one process needs for the genesis ledger is some seconds. The
   limit is high for a slow machine. *)
let ready_timeout_sec = 600

let account i : Json_layout.Accounts.Single.t =
  let open Signature_lib in
  let field = Snark_params.Tick.Field.of_int (i + 1) in
  { Json_layout.Accounts.Single.default with
    pk =
      (Keypair.create ()).public_key |> Public_key.compress
      |> Public_key.Compressed.to_base58_check
  ; balance = Currency.Balance.of_mina_int_exn 1
  ; zkapp =
      Some
        { app_state =
            field
            :: List.init
                 (Mina_base.Zkapp_state.max_size_int - 1)
                 ~f:(Fn.const Snark_params.Tick.Field.zero)
        ; verification_key = None
        ; zkapp_version = Mina_numbers.Zkapp_version.zero
        ; action_state = List.init 5 ~f:(Fn.const field)
        ; last_action_slot = 0
        ; proved_state = false
        ; zkapp_uri = ""
        }
  }

(* The configuration of the test network, with a ledger of [num_accounts]
   zkApp accounts. *)
let write_config ~network_config ~path =
  let ledger : Json_layout.Ledger.t =
    { accounts = Some (List.init num_accounts ~f:account)
    ; num_accounts = None
    ; balances = []
    ; hash = None
    ; s3_data_hash = None
    ; name = Some "concurrent_writers"
    ; add_genesis_winner = Some true
    }
  in
  let config =
    match Yojson.Safe.from_file network_config with
    | `Assoc fields ->
        `Assoc
          (List.Assoc.add fields ~equal:String.equal "ledger"
             (Json_layout.Ledger.to_yojson ledger) )
    | _ ->
        failwithf "%s is not a JSON object" network_config ()
  in
  Yojson.Safe.to_file path config

(* The number of rows of each table of the database. *)
let row_counts uri =
  Psql.run_command ~connection:(Psql.Conn_str uri)
    "SELECT table_name || '=' || (xpath('/row/n/text()', \
     query_to_xml(format('SELECT count(*) AS n FROM %I', table_name), false, \
     true, '')))[1]::text FROM information_schema.tables WHERE table_schema = \
     'public' AND table_type = 'BASE TABLE' ORDER BY table_name"
  >>| Or_error.ok_exn >>| String.split_lines
  >>| List.filter_map ~f:(fun line ->
          match String.split (String.strip line) ~on:'=' with
          | [ table; rows ] ->
              Some (table, Int.of_string rows)
          | _ ->
              None )

(* The tables of [expected] that have a different number of rows in [actual],
   as [table: rows in actual, rows in expected]. *)
let different_tables ~expected actual =
  List.filter_map expected ~f:(fun (table, rows) ->
      let actual_rows = List.Assoc.find actual table ~equal:String.equal in
      if [%equal: int option] actual_rows (Some rows) then None
      else
        Some
          (sprintf "%s: %s, one writer %d" table
             (Option.value_map actual_rows ~default:"no table" ~f:Int.to_string)
             rows ) )

let check_equal ~case ~expected actual =
  match different_tables ~expected actual with
  | [] ->
      Ok ()
  | different ->
      Or_error.errorf
        "%s: the database is different from the database of one writer. Number \
         of rows: %s"
        case
        (String.concat ~sep:"; " different)

(* The constraints that [upgrade.sql] adds. *)
let drop_content_constraints uri =
  Psql.run_command ~connection:(Psql.Conn_str uri)
    "ALTER TABLE timing_info DROP CONSTRAINT timing_info_content_key; ALTER \
     TABLE zkapp_states DROP CONSTRAINT zkapp_states_elements_key; ALTER TABLE \
     zkapp_action_states DROP CONSTRAINT zkapp_action_states_elements_key; \
     DROP INDEX zkapp_accounts_content_key"
  >>| Or_error.ignore_m

(* Start one archive process for each port, all at the same time, and wait
   until each of them has the genesis ledger in the database: the server port
   opens after that.

   Each process has its own TMPDIR. A process keeps its genesis ledger in a
   cache directory below TMPDIR, and two processes cannot make the same cache
   directory at the same time. *)
let load_genesis_ledger ~config_file ~postgres_uri ~temp_dir ~server_ports =
  let start server_port =
    let config =
      Archive.Config.create ~config_file ~postgres_uri ~server_port
    in
    let tmpdir = temp_dir ^/ sprintf "archive_%d" server_port in
    let%bind () = Async.Unix.mkdir ~p:() tmpdir in
    let%map _, process =
      Archive.Executor.run_in_background Archive.Executor.AutoDetect
        ~args:(Archive.Config.to_args config)
        ~env:(`Extend [ ("TMPDIR", tmpdir) ])
        ()
    in
    { Archive.Process.process; config }
  in
  let wait_ready (archive : Archive.Process.t) =
    let server_port = archive.config.server_port in
    Deferred.any
      [ Archive_healthcheck.wait_db_and_server_ready ~postgres_uri ~server_port
          ~timeout:ready_timeout_sec ()
      ; ( match%map Async.Process.wait archive.process with
        | Ok () ->
            Or_error.errorf "The archive on port %d stopped" server_port
        | Error status ->
            Or_error.errorf "The archive on port %d stopped: %s" server_port
              (Unix.Exit_or_signal.to_string_hum (Error status)) )
      ]
  in
  let%bind archives = Deferred.List.map ~how:`Parallel server_ports ~f:start in
  Monitor.protect
    ~finally:(fun () ->
      Deferred.List.iter archives ~f:(fun archive ->
          Archive.Process.force_kill archive |> Deferred.ignore_m ) )
    (fun () ->
      Deferred.List.map ~how:`Parallel archives ~f:wait_ready
      >>| Or_error.combine_errors_unit )

let test_case (test_data : t) =
  let config_file = test_data.temp_dir ^/ "concurrent_writers.json" in
  write_config
    ~network_config:(Network_data.genesis_ledger_path test_data.network_data)
    ~path:config_file ;
  let load_genesis_ledger =
    load_genesis_ledger ~config_file ~temp_dir:test_data.temp_dir
  in
  let two_writers_uri = test_data.config.postgres_uri in
  let server_uri =
    Uri.with_path (Uri.of_string two_writers_uri) "" |> Uri.to_string
  in
  let new_database prefix =
    let%map db =
      Psql.create_random_mina_db ~connection:(Psql.Conn_str server_uri) ~prefix
    in
    server_uri ^ "/" ^ db
  in
  let%bind one_writer_uri = new_database "one_writer" in
  let%bind not_migrated_uri = new_database "not_migrated" in
  let result =
    let open Deferred.Or_error.Let_syntax in
    let%bind () =
      load_genesis_ledger ~postgres_uri:one_writer_uri ~server_ports:[ 3040 ]
    in
    let%bind.Deferred expected = row_counts one_writer_uri in
    let%bind () =
      if List.is_empty expected then
        Deferred.Or_error.error_string "The database has no tables"
      else return ()
    in
    let%bind () =
      load_genesis_ledger ~postgres_uri:two_writers_uri
        ~server_ports:[ 3041; 3042 ]
    in
    let%bind () =
      Deferred.map
        (row_counts two_writers_uri)
        ~f:(check_equal ~case:"Two writers" ~expected)
    in
    let%bind () = drop_content_constraints not_migrated_uri in
    let%bind () =
      load_genesis_ledger ~postgres_uri:not_migrated_uri
        ~server_ports:[ 3043; 3044 ]
    in
    let%bind.Deferred not_migrated = row_counts not_migrated_uri in
    let%bind () =
      Psql.run_script_or_error ~connection:(Psql.Conn_str not_migrated_uri)
        ( Archive.Scripts.filepath `Upgrade
        |> Option.value_exn ~message:"Failed to find upgrade script" )
    in
    let%map () =
      Deferred.map
        (row_counts not_migrated_uri)
        ~f:(check_equal ~case:"Two writers, then upgrade.sql" ~expected)
    in
    different_tables ~expected not_migrated
  in
  match%map result with
  | Ok merged ->
      (* Without the constraints, duplicate rows are very probable with
         [num_accounts] accounts, but not certain. *)
      print_endline
        ( if List.is_empty merged then
          "The two writers made no duplicate rows: upgrade.sql had nothing to \
           merge"
        else
          "upgrade.sql merged the duplicate rows of the two writers. Number of \
           rows before: "
          ^ String.concat ~sep:"; " merged ) ;
      Mina_automation_fixture.Intf.Passed
  | Error e ->
      Failed e
