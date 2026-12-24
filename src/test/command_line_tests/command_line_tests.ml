open Core
open Async
open Mina_automation
open Signature_lib

module BackgroundMode = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind () =
      Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
    in
    let%bind process = Daemon.start daemon in
    let%bind result = Daemon.wait_for_node_init process in
    let%bind () =
      match result with
      | Ok () ->
          Deferred.return ()
      | Error e ->
          let () = printf "Error:\n%s\n" (Error.to_string_hum e) in
          let log_file = Daemon.Config.ConfigDirs.mina_log test.config.dirs in
          let%bind logs = Reader.file_contents log_file in
          let () = printf "Daemon logs:\n%s\n" logs in
          Writer.flushed (Lazy.force Writer.stdout)
    in
    let%map () = Daemon.Client.stop_daemon process.client in
    Mina_automation_fixture.Intf.Passed
end

module DaemonRecover = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    (let daemon = Daemon.of_config test.config in
     let%bind () = Daemon.Config.generate_keys test.config in
     let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
     let%bind () =
       Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
     in
     let%bind process = Daemon.start daemon in
     let%bind.Deferred.Result () = Daemon.wait_for_node_init process in
     let%bind.Deferred.Result _ = Daemon.Process.force_kill process in
     let%bind process = Daemon.start daemon in
     let%bind.Deferred.Result () = Daemon.wait_for_node_init process in
     let%map () = Daemon.Client.stop_daemon process.client in
     Ok () )
    >>| function
    | Ok () -> Mina_automation_fixture.Intf.Passed | Error err -> Failed err
end

let contain_log_output output =
  String.is_substring ~substring:"{\"timestamp\":" output

let log_contains_structured_async_exception logs =
  String.split_lines logs
  |> List.exists ~f:(fun line ->
         match Yojson.Safe.from_string line with
         | exception _ ->
             false
         | json -> (
             match Yojson.Safe.Util.member "message" json with
             | `String "Unhandled Async exception: $exn" -> (
                 match
                   Yojson.Safe.Util.member "metadata" json
                   |> Yojson.Safe.Util.member "exn"
                 with
                 | `Null ->
                     false
                 | _ ->
                     true )
             | _ ->
                 false ) )

module LedgerHash = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let client = Daemon.client daemon in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind _ =
      Mina_automation_fixture.Daemon.generate_random_accounts daemon ledger_file
    in
    let%map hash = Daemon.Client.ledger_hash client ~ledger_file in
    if contain_log_output hash then
      Mina_automation_fixture.Intf.Failed
        (Error.of_string "output contains log")
    else if not (String.is_prefix ~prefix:"j" hash) then
      Failed (Error.of_string "invalid ledger hash prefix")
    else if Int.( <> ) (String.length hash) 52 then
      Failed
        (Error.createf "invalid ledger hash length (%d)" (String.length hash))
    else Passed
end

module LedgerCurrency = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let client = Daemon.client daemon in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind accounts =
      Mina_automation_fixture.Daemon.generate_random_accounts daemon ledger_file
    in
    let total_currency =
      List.map accounts ~f:(fun account ->
          Currency.Balance.to_nanomina_int account.balance )
      |> List.sum (module Int) ~f:Fn.id
    in
    let%map output = Daemon.Client.ledger_currency client ~ledger_file in
    let actual = Scanf.sscanf output "MINA : %f" Fn.id in
    let total_currency_float = float_of_int total_currency /. 1000000000.0 in

    if contain_log_output output then
      Mina_automation_fixture.Intf.Failed
        (Error.of_string "output contains log")
    else if not Float.(abs (total_currency_float - actual) < 0.001) then
      Failed
        (Error.createf "invalid mina total count %f vs %f" total_currency_float
           actual )
    else Passed
end

module ExportSnarkedLedger = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let parse_accounts output =
    try
      let json = Yojson.Safe.from_string output in
      match Runtime_config.Accounts.of_yojson json with
      | Ok accounts ->
          Ok accounts
      | Error err ->
          Error err
    with exn -> Error (Exn.to_string exn)

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind () = Daemon.Config.generate_keys test.config in
    let%bind () =
      Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
    in
    let%bind process = Daemon.start daemon in
    let%bind bootstrap_result = Daemon.wait_for_node_init process in
    let%bind bootstrap_ok =
      match bootstrap_result with
      | Ok () ->
          Deferred.return true
      | Error e ->
          let () = printf "Error:\n%s\n" (Error.to_string_hum e) in
          let log_file = Daemon.Config.ConfigDirs.mina_log test.config.dirs in
          let%bind logs = Reader.file_contents log_file in
          let () = printf "Daemon logs:\n%s\n" logs in
          let%map () = Daemon.Client.stop_daemon process.client in
          false
    in
    if not bootstrap_ok then
      Deferred.return
        (Mina_automation_fixture.Intf.Failed
           (Error.of_string "Daemon failed to bootstrap") )
    else
      let%bind output =
        Daemon.Client.ledger_export_snarked_ledger process.client
      in
      let%map () = Daemon.Client.stop_daemon process.client in
      if contain_log_output output then
        Mina_automation_fixture.Intf.Failed
          (Error.of_string "output contains log")
      else
        match parse_accounts output with
        | Ok _ ->
            Passed
        | Error err ->
            Failed (Error.createf "invalid JSON output: %s" err)
end

module AdvancedPrintSignatureKind = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let client = Daemon.client daemon in
    let%map output = Daemon.Client.advanced_print_signature_kind client in
    let expected = "testnet" in

    if contain_log_output output then
      Mina_automation_fixture.Intf.Failed
        (Error.of_string "output contains log")
    else if not (String.equal expected (String.strip output)) then
      Failed (Error.createf "invalid signature kind %s vs %s" expected output)
    else Passed
end

module AdvancedCompileTimeConstants = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let client = Daemon.client daemon in
    let%bind config_content = Daemon.Client.test_ledger client ~n:10 in
    let config_content =
      Printf.sprintf "{ \"ledger\":{ \"accounts\":%s } }" config_content
    in
    let temp_file = Filename.temp_file "commandline" "ledger.json" in
    Yojson.Safe.from_string config_content |> Yojson.Safe.to_file temp_file ;
    let%map output =
      Daemon.Client.advanced_compile_time_constants client
        ~config_file:temp_file
    in

    if contain_log_output output then
      Mina_automation_fixture.Intf.Failed
        (Error.of_string "output contains log")
    else Passed
end

module AdvancedConstraintSystemDigests = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let client = Daemon.client daemon in
    let%map output = Daemon.Client.advanced_constraint_system_digests client in

    if contain_log_output output then
      Mina_automation_fixture.Intf.Failed
        (Error.of_string "output contains log")
    else Passed
end

(** Test the auto hard fork config generation using a single node and a small
    random genesis ledger. No transactions are submitted to the daemon, but it
    does still start up as a block producer and create blocks so that consensus
    will advance past the test's [slot_chain_end]. *)
module AutoHardforkConfigGeneration = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let slot_tx_end = 3

  let slot_chain_end = slot_tx_end + 6

  let hard_fork_genesis_slot_delta = 1

  let slot_duration_ms = 10000

  let assert_file_exists ~path ~error_msg =
    let%map.Deferred exists = Sys.file_exists path in
    match exists with
    | `Yes ->
        Ok ()
    | `No | `Unknown ->
        Error (Error.of_string error_msg)

  let of_option opt ~error =
    Result.of_option opt ~error:(Error.of_string error) |> Deferred.return

  let validate_generated_config ~conf_dir ~old_genesis_timestamp =
    let open Deferred.Or_error.Let_syntax in
    (* The config is generated in a subdirectory *)
    let auto_fork_dir = conf_dir ^/ "auto-fork-mesa-devnet" in
    let daemon_json = auto_fork_dir ^/ "daemon.json" in
    let activated = auto_fork_dir ^/ "activated" in
    let%bind () =
      assert_file_exists ~path:daemon_json
        ~error_msg:"daemon.json was not generated"
    in
    let%bind () =
      assert_file_exists ~path:activated
        ~error_msg:"activated file was not created"
    in
    (* All files exist, now validate config contents *)
    let expected_fork_slot = slot_chain_end + hard_fork_genesis_slot_delta in
    (* Read and parse config using Runtime_config *)
    let%bind daemon_config =
      Yojson.Safe.from_file daemon_json
      |> Runtime_config.of_yojson
      |> Result.map_error ~f:Error.of_string
      |> Deferred.return
    in
    (* Extract proof.fork.global_slot_since_genesis *)
    let%bind proof =
      of_option daemon_config.proof
        ~error:"Generated config missing proof field"
    in
    let%bind fork =
      of_option proof.fork ~error:"Generated config missing proof.fork field"
    in
    let fork_slot = fork.global_slot_since_genesis in
    (* Verify fork slot *)
    let%bind () =
      if fork_slot <> expected_fork_slot then
        Deferred.Or_error.error_string
          (sprintf "proof.fork.global_slot_since_genesis is %d, expected %d"
             fork_slot expected_fork_slot )
      else Deferred.Or_error.return ()
    in
    (* Extract new genesis timestamp *)
    let%bind new_genesis =
      of_option daemon_config.genesis
        ~error:"Generated config missing genesis field"
    in
    let%bind new_genesis_timestamp =
      of_option new_genesis.genesis_state_timestamp
        ~error:"Generated config missing genesis_state_timestamp"
    in
    (* Parse timestamps and calculate expected offset *)
    let old_time = Time.of_string old_genesis_timestamp in
    let new_time = Time.of_string new_genesis_timestamp in
    let expected_offset_ms =
      Int64.( * )
        (Int64.of_int expected_fork_slot)
        (Int64.of_int slot_duration_ms)
    in
    let actual_offset_ms =
      Time.diff new_time old_time |> Time.Span.to_ms |> Int64.of_float
    in
    (* Verify timestamp offset *)
    if Int64.( <> ) actual_offset_ms expected_offset_ms then
      Deferred.Or_error.error_string
        (sprintf
           "Genesis timestamp offset is %Ld ms, expected %Ld ms (fork_slot=%d \
            * slot_duration=%d ms)"
           actual_offset_ms expected_offset_ms expected_fork_slot
           slot_duration_ms )
    else Deferred.Or_error.return ()

  let generate_hardfork_config daemon output =
    (* Generate 10 test accounts *)
    let client = Daemon.client daemon in
    let%map ledger_content = Daemon.Client.test_ledger client ~n:10 in
    let all_accounts =
      Yojson.Safe.from_string ledger_content
      |> Runtime_config.Accounts.of_yojson |> Result.ok_or_failwith
    in
    (* Take the first account as block producer and set its balance *)
    let block_producer_account, other_accounts =
      match all_accounts with
      | first :: rest ->
          let block_producer_balance =
            Currency.Balance.of_mina_int_exn 10000000
          in
          ({ first with balance = block_producer_balance }, rest)
      | [] ->
          failwith "No accounts generated"
    in
    (* Extract keypair from the block producer account *)
    let block_producer_kp =
      let pk_compressed =
        Public_key.Compressed.of_base58_check_exn block_producer_account.pk
      in
      let public_key =
        Public_key.decompress pk_compressed
        |> Option.value_exn
             ~message:"Failed to decompress block producer public key"
      in
      let private_key =
        block_producer_account.sk
        |> Option.value_exn
             ~message:"Block producer account missing private key"
        |> Private_key.of_base58_check_exn
      in
      { Keypair.public_key; private_key }
    in
    let accounts = block_producer_account :: other_accounts in
    let ledger : Runtime_config.Ledger.t =
      { base = Accounts accounts
      ; num_accounts = None
      ; balances = []
      ; hash = None
      ; s3_data_hash = None
      ; name = None
      ; add_genesis_winner = Some true
      }
    in
    let daemon : Runtime_config.Daemon.t =
      { txpool_max_size = None
      ; peer_list_url = None
      ; max_zkapp_segment_per_transaction = None
      ; max_event_elements = None
      ; max_action_elements = None
      ; zkapp_cmd_limit_hardcap = None
      ; slot_tx_end = Some slot_tx_end
      ; slot_chain_end = Some slot_chain_end
      ; hard_fork_genesis_slot_delta = Some hard_fork_genesis_slot_delta
      ; minimum_user_command_fee = None
      ; network_id = None
      ; sync_ledger_max_subtree_depth = None
      ; sync_ledger_default_subtree_depth = None
      }
    in
    let proof =
      Runtime_config.Proof_keys.make ~block_window_duration_ms:slot_duration_ms
        ()
    in
    (* Set genesis timestamp to a few minutes in the future *)
    let now_unix_ts = Unix.time () |> Float.to_int in
    let delay_minutes = 2 in
    let genesis_unix_ts =
      now_unix_ts - (now_unix_ts mod 60) + (delay_minutes * 60)
    in
    let genesis_timestamp =
      Time.of_span_since_epoch (Time.Span.of_int_sec genesis_unix_ts)
      |> Time.to_string_iso8601_basic ~zone:Time.Zone.utc
    in
    let genesis : Runtime_config.Genesis.t =
      { k = None
      ; delta = None
      ; slots_per_epoch = None
      ; slots_per_sub_window = None
      ; grace_period_slots = None
      ; genesis_state_timestamp = Some genesis_timestamp
      }
    in
    let runtime_config =
      Runtime_config.make ~ledger ~daemon ~proof ~genesis ()
    in
    Runtime_config.to_yojson runtime_config |> Yojson.Safe.to_file output ;
    (block_producer_kp, genesis_timestamp)

  let test_case (test : t) =
    let open Deferred.Let_syntax in
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    (* Generate config with hardfork parameters and get block producer keypair *)
    let%bind block_producer_kp, old_genesis_timestamp =
      generate_hardfork_config daemon ledger_file
    in
    (* Write block producer key to file *)
    let bp_key_path = test.config.dirs.conf ^/ "bp-key" in
    let password =
      lazy (Deferred.return @@ Bytes.of_string "naughty blue worm")
    in
    let%bind () =
      Secrets.Keypair.write_exn block_producer_kp ~privkey_path:bp_key_path
        ~password
    in
    (* Start daemon with migrate-exit flag and block producer key *)
    let%bind process =
      Daemon.start ~hardfork_handling:"migrate-exit"
        ~block_producer_key:bp_key_path daemon
    in
    (* Wait for daemon to bootstrap *)
    let%bind result = Daemon.wait_for_node_init process in
    let%bind () =
      match result with
      | Ok () ->
          Deferred.return ()
      | Error e ->
          let () = printf "Error:\n%s\n" (Error.to_string_hum e) in
          let log_file = Daemon.Config.ConfigDirs.mina_log test.config.dirs in
          let%bind logs = Reader.file_contents log_file in
          let () = printf "Daemon logs:\n%s\n" logs in
          Writer.flushed (Lazy.force Writer.stdout)
    in
    (* Poll for activated file to appear (with 10 minute timeout) *)
    let conf_dir = test.config.dirs.conf in
    let auto_fork_dir = conf_dir ^/ "auto-fork-mesa-devnet" in
    let activated = auto_fork_dir ^/ "activated" in
    let start_time = Core.Time.now () in
    let timeout = Core.Time.Span.of_min 10. in
    let rec poll_for_activated () =
      let%bind.Deferred activated_exists = Sys.file_exists activated in
      match activated_exists with
      | `Yes ->
          Deferred.return `Success
      | `No | `Unknown ->
          if
            Core.Time.Span.( > )
              (Core.Time.diff (Core.Time.now ()) start_time)
              timeout
          then Deferred.return `Timeout
          else
            let%bind.Deferred () = Async.after (Core.Time.Span.of_sec 5.) in
            poll_for_activated ()
    in
    let%bind.Deferred result = poll_for_activated () in
    match result with
    | `Timeout ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string "Hardfork config was not generated within timeout")
          )
    | `Success -> (
        (* Wait for daemon to auto-shutdown after generating hardfork config *)
        match%bind.Deferred
          Async.Clock.with_timeout (Core.Time.Span.of_min 5.)
            (Process.wait process.process)
        with
        | `Timeout ->
            Deferred.return
              (Mina_automation_fixture.Intf.Failed
                 (Error.of_string
                    "Daemon did not shut down within 5 minutes after \
                     generating hardfork config" ) )
        | `Result (Ok ()) -> (
            (* Daemon exited cleanly with code 0, validate generated config *)
            match%map.Deferred
              validate_generated_config ~conf_dir ~old_genesis_timestamp
            with
            | Ok () ->
                Mina_automation_fixture.Intf.Passed
            | Error err ->
                Mina_automation_fixture.Intf.Failed err )
        | `Result (Error (`Exit_non_zero exit_code)) ->
            Deferred.return
              (Mina_automation_fixture.Intf.Failed
                 (Error.createf "Daemon exited with non-zero status: %d"
                    exit_code ) )
        | `Result (Error (`Signal signal)) ->
            Deferred.return
              (Mina_automation_fixture.Intf.Failed
                 (Error.createf "Daemon terminated by signal: %s"
                    (Core.Signal.to_string signal) ) ) )
end

module HardforkStateDirMismatch = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind () =
      Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
    in
    let%bind process =
      Daemon.start
        ~env:(`Extend [ ("MINA_HARDFORK_STATE_DIR", "/nonexistent") ])
        daemon
    in
    match%bind
      Async.Clock.with_timeout (Core.Time.Span.of_sec 5.)
        (Process.wait process.process)
    with
    | `Timeout ->
        let%map _ = Daemon.Process.force_kill process in
        Mina_automation_fixture.Intf.Failed
          (Error.of_string "Daemon did not exit within 5 seconds")
    | `Result (Ok ()) ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string "Daemon exited with code 0, expected non-zero") )
    | `Result (Error (`Exit_non_zero _)) ->
        Deferred.return Mina_automation_fixture.Intf.Passed
    | `Result (Error (`Signal signal)) ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.createf "Daemon terminated by signal: %s"
                (Core.Signal.to_string signal) ) )
end

module MisconfiguredWalletCrashLog = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    (* Use a config directory private to this test: the shared default config
       dir is reused by every test in this binary, and a daemon booted by an
       earlier test leaves [wallets/store] behind as a directory, which would
       make the [write_all] below fail with [Is a directory]. *)
    let dirs = Daemon.Config.ConfigDirs.create ~root_path:test.temp_dir () in
    let config = Daemon.Config.create ~dirs ~config:test.config.config () in
    let daemon = Daemon.of_config config in
    let%bind () = Daemon.Config.generate_keys config in
    let ledger_file = dirs.conf ^/ "daemon.json" in
    let%bind () =
      Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
    in
    let wallets_dir = dirs.conf ^/ "wallets" in
    Core.Unix.mkdir_p wallets_dir ;
    Out_channel.write_all (wallets_dir ^/ "store") ~data:"not a directory" ;
    let%bind process = Daemon.start daemon in
    match%bind
      Async.Clock.with_timeout
        (Core.Time.Span.of_sec 15.)
        (Process.wait process.process)
    with
    | `Timeout ->
        let%map _ = Daemon.Process.force_kill process in
        Mina_automation_fixture.Intf.Failed
          (Error.of_string "Daemon did not exit within 15 seconds")
    | `Result (Ok ()) ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string "Daemon exited with code 0, expected non-zero") )
    | `Result (Error (`Signal signal)) ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.createf "Daemon terminated by signal: %s"
                (Core.Signal.to_string signal) ) )
    | `Result (Error (`Exit_non_zero _)) -> (
        let log_file = Daemon.Config.ConfigDirs.mina_log dirs in
        match%map
          Monitor.try_with (fun () -> Reader.file_contents log_file)
        with
        | Error exn ->
            Mina_automation_fixture.Intf.Failed
              (Error.createf "Could not read daemon log %s: %s" log_file
                 (Exn.to_string exn) )
        | Ok logs ->
            if log_contains_structured_async_exception logs then
              Mina_automation_fixture.Intf.Passed
            else
              Failed
                (Error.createf
                   "Daemon log did not contain structured unhandled async \
                    exception metadata. Logs:\n\
                    %s"
                   logs ) )
end

module ConfigFileOverride = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let client = Daemon.client daemon in
    let%bind () = Daemon.Config.generate_keys test.config in
    (* Generate 10 test accounts *)
    let%bind ledger_content = Daemon.Client.test_ledger client ~n:10 in
    let accounts =
      Yojson.Safe.from_string ledger_content
      |> Runtime_config.Accounts.of_yojson |> Result.ok_or_failwith
    in
    (* Build base config: ledger + fork A + daemon with network_id *)
    let ledger : Runtime_config.Ledger.t =
      { base = Accounts accounts
      ; num_accounts = None
      ; balances = []
      ; hash = None
      ; s3_data_hash = None
      ; name = None
      ; add_genesis_winner = Some true
      }
    in
    let daemon_cfg : Runtime_config.Daemon.t =
      { txpool_max_size = None
      ; peer_list_url = None
      ; max_zkapp_segment_per_transaction = None
      ; max_event_elements = None
      ; max_action_elements = None
      ; zkapp_cmd_limit_hardcap = None
      ; slot_tx_end = None
      ; slot_chain_end = None
      ; hard_fork_genesis_slot_delta = None
      ; minimum_user_command_fee = None
      ; network_id = Some "obvious-base-config-network-id-for-test"
      ; sync_ledger_max_subtree_depth = None
      ; sync_ledger_default_subtree_depth = None
      }
    in
    let fork_a : Runtime_config.Fork_config.t =
      { state_hash = "3NKSvjaGSKiQuAt8BP1b1VCpLbJc9RcEFjYCaBYsJJFdrtd6tpaV"
      ; blockchain_length = 100
      ; global_slot_since_genesis = 200
      }
    in
    let proof_a = Runtime_config.Proof_keys.make ~fork:fork_a () in
    let base_config =
      Runtime_config.make ~ledger ~daemon:daemon_cfg ~proof:proof_a ()
    in
    (* Write base config as daemon.json *)
    let base_file = test.config.dirs.conf ^/ "daemon.json" in
    Runtime_config.to_yojson base_config |> Yojson.Safe.to_file base_file ;
    (* Build override config: only fork B, no ledger, no daemon *)
    let fork_b : Runtime_config.Fork_config.t =
      { state_hash = "3NLRTfY4kZyJtvaP4dFenDcxfoMfT3uEpkWS913KkeXLtziyVd15"
      ; blockchain_length = 500
      ; global_slot_since_genesis = 1000
      }
    in
    let proof_b = Runtime_config.Proof_keys.make ~fork:fork_b () in
    let override_config = Runtime_config.make ~proof:proof_b () in
    (* Write override config *)
    let override_file = test.config.dirs.conf ^/ "override.json" in
    Runtime_config.to_yojson override_config
    |> Yojson.Safe.to_file override_file ;
    (* Start daemon with override config file *)
    let%bind process = Daemon.start ~config_files:[ override_file ] daemon in
    let%bind result = Daemon.wait_for_node_init process in
    let%bind () =
      match result with
      | Ok () ->
          Deferred.return ()
      | Error e ->
          let () = printf "Error:\n%s\n" (Error.to_string_hum e) in
          let log_file = Daemon.Config.ConfigDirs.mina_log test.config.dirs in
          let%bind logs = Reader.file_contents log_file in
          let () = printf "Daemon logs:\n%s\n" logs in
          Writer.flushed (Lazy.force Writer.stdout)
    in
    (* Query merged runtime config from daemon *)
    let%bind output =
      Daemon.Client.advanced_runtime_config process.client
        ~rest_port:test.config.rest_port
    in
    let%bind () = Daemon.Client.stop_daemon process.client in
    (* Parse and verify the merged config *)
    let validate () =
      let of_option opt ~error =
        Result.of_option opt ~error:(Error.of_string error) |> Deferred.return
      in
      let open Deferred.Or_error.Let_syntax in
      let%bind merged_config =
        Yojson.Safe.from_string output
        |> Runtime_config.of_yojson
        |> Result.map_error ~f:Error.of_string
        |> Deferred.return
      in
      (* Verify fork B won (override) *)
      let%bind proof =
        of_option merged_config.proof ~error:"Merged config missing proof field"
      in
      let%bind fork =
        of_option proof.fork ~error:"Merged config missing proof.fork field"
      in
      let%bind () =
        if Runtime_config.Fork_config.equal fork fork_b then
          Deferred.Or_error.return ()
        else
          Deferred.Or_error.error_string
            "Merged proof.fork does not match expected fork B"
      in
      (* Verify daemon.network_id preserved from base *)
      let%bind daemon_merged =
        of_option merged_config.daemon
          ~error:"Merged config missing daemon field"
      in
      let expected_network_id = "obvious-base-config-network-id-for-test" in
      let%bind () =
        match daemon_merged.network_id with
        | Some id when String.equal id expected_network_id ->
            Deferred.Or_error.return ()
        | Some id ->
            Deferred.Or_error.error_string
              (sprintf "daemon.network_id is %s, expected %s" id
                 expected_network_id )
        | None ->
            Deferred.Or_error.error_string
              (sprintf "daemon.network_id is None, expected Some %s"
                 expected_network_id )
      in
      (* Verify ledger preserved from base *)
      let%bind () =
        match merged_config.ledger with
        | Some _ ->
            Deferred.Or_error.return ()
        | None ->
            Deferred.Or_error.error_string
              "Merged config missing ledger (should be preserved from base)"
      in
      Deferred.Or_error.return ()
    in
    validate ()
    >>| function
    | Ok () ->
        Mina_automation_fixture.Intf.Passed
    | Error err ->
        Mina_automation_fixture.Intf.Failed err
end

module PeerListUrlInvalidScheme = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind () =
      Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
    in
    let%bind process =
      Daemon.start ~peer_list_url:"ftp://invalid-scheme.example.com/peers.txt"
        daemon
    in
    match%bind
      Async.Clock.with_timeout
        (Core.Time.Span.of_sec 30.)
        (Process.wait process.process)
    with
    | `Timeout ->
        let%bind _ = Daemon.Process.force_kill process in
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string "Daemon did not exit within 30 seconds") )
    | `Result (Ok ()) ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string
                "Daemon exited with code 0, expected non-zero for invalid \
                 peer-list-url scheme" ) )
    | `Result (Error (`Exit_non_zero _)) ->
        Deferred.return Mina_automation_fixture.Intf.Passed
    | `Result (Error (`Signal signal)) ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string
                (sprintf "Daemon terminated by signal: %s"
                   (Core.Signal.to_string signal) ) ) )
end

module PeerListUrlNoScheme = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind () =
      Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
    in
    let%bind process = Daemon.start ~peer_list_url:"not-a-url-at-all" daemon in
    match%bind
      Async.Clock.with_timeout
        (Core.Time.Span.of_sec 30.)
        (Process.wait process.process)
    with
    | `Timeout ->
        let%bind _ = Daemon.Process.force_kill process in
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string "Daemon did not exit within 30 seconds") )
    | `Result (Ok ()) ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string
                "Daemon exited with code 0, expected non-zero for \
                 peer-list-url without scheme" ) )
    | `Result (Error (`Exit_non_zero _)) ->
        Deferred.return Mina_automation_fixture.Intf.Passed
    | `Result (Error (`Signal signal)) ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string
                (sprintf "Daemon terminated by signal: %s"
                   (Core.Signal.to_string signal) ) ) )
end

module PeerListUrlHttpWarning = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind () =
      Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
    in
    let%bind process =
      Daemon.start
        ~peer_list_url:"http://bootnodes.minaprotocol.com/networks/devnet.txt"
        daemon
    in
    (* The daemon should not crash immediately from URL validation.
       Give it a few seconds to get past the peer-list-url check. *)
    let%bind () = after (Core.Time.Span.of_sec 10.) in
    (* Check if the process is still running *)
    let%bind process_status =
      Async.Clock.with_timeout (Core.Time.Span.of_sec 1.)
        (Process.wait process.process)
    in
    let%bind () =
      match process_status with
      | `Timeout ->
          (* Still running, kill it *)
          let%map _ = Daemon.Process.force_kill process in
          ()
      | `Result _ ->
          Deferred.return ()
    in
    (* Read log file and check for HTTP warning *)
    let log_file = Daemon.Config.ConfigDirs.mina_log test.config.dirs in
    let%bind log_exists = Sys.file_exists log_file in
    let%map logs =
      match log_exists with
      | `Yes ->
          Reader.file_contents log_file
      | `No | `Unknown ->
          Deferred.return ""
    in
    if
      String.is_substring logs ~substring:"HTTP instead of HTTPS"
      || String.is_substring logs ~substring:"insecure"
    then Mina_automation_fixture.Intf.Passed
    else
      Mina_automation_fixture.Intf.Failed
        (Error.of_string
           "Expected warning about HTTP being insecure in daemon logs" )
end

module PeerListUrlValidHttps = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind () =
      Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
    in
    let%bind process =
      Daemon.start
        ~peer_list_url:"https://bootnodes.minaprotocol.com/networks/devnet.txt"
        daemon
    in
    (* The daemon should not crash immediately from URL validation.
       Give it a few seconds to get past the peer-list-url check. *)
    let%bind () = after (Core.Time.Span.of_sec 5.) in
    (* Check if the process is still running *)
    match%bind
      Async.Clock.with_timeout (Core.Time.Span.of_sec 1.)
        (Process.wait process.process)
    with
    | `Timeout ->
        (* Still running = good, the URL was accepted *)
        let%bind _ = Daemon.Process.force_kill process in
        Deferred.return Mina_automation_fixture.Intf.Passed
    | `Result (Ok ()) ->
        (* Exited cleanly - also fine, URL was accepted *)
        Deferred.return Mina_automation_fixture.Intf.Passed
    | `Result (Error (`Exit_non_zero exit_code)) ->
        (* Check if exit was due to URL validation by reading logs *)
        let log_file = Daemon.Config.ConfigDirs.mina_log test.config.dirs in
        let%bind log_exists = Sys.file_exists log_file in
        let%bind logs =
          match log_exists with
          | `Yes ->
              Reader.file_contents log_file
          | `No | `Unknown ->
              Deferred.return ""
        in
        if
          String.is_substring logs
            ~substring:"peer-list-url must be a valid URL"
        then
          Deferred.return
            (Mina_automation_fixture.Intf.Failed
               (Error.of_string "Daemon rejected valid https peer-list-url") )
        else
          (* Non-zero exit for other reasons is acceptable *)
          Deferred.return
            (Mina_automation_fixture.Intf.Warning
               (sprintf "Daemon exited with code %d (not due to URL validation)"
                  exit_code ) )
    | `Result (Error (`Signal signal)) ->
        Deferred.return
          (Mina_automation_fixture.Intf.Failed
             (Error.of_string
                (sprintf "Daemon terminated by signal: %s"
                   (Core.Signal.to_string signal) ) ) )
end

(** Verify the daemon sends node-status reports to the configured URL.

    Starts a mock HTTP server, boots the daemon with [--node-status-url]
    pointing at it, waits for bootstrap, then polls the mock for collected
    payloads and validates expected JSON fields are present. *)
module NodeStatusReport = struct
  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let default_mock_server_port = 19876

  let mock_server_port =
    Sys.getenv "MINA_NODE_STATUS_MOCK_PORT"
    |> Option.bind ~f:(fun s -> Option.try_with (fun () -> Int.of_string s))
    |> Option.value ~default:default_mock_server_port

  (** Poll [/collected-status] until at least one payload arrives. *)
  let poll_for_status ~port ~timeout_min =
    let start_time = Core.Time.now () in
    let timeout = Core.Time.Span.of_min timeout_min in
    let rec go () =
      let%bind statuses_result =
        Node_status_mock_server.collected_status ~port
      in
      match statuses_result with
      | Error (raw, msg) ->
          Deferred.return
            (Error
               (sprintf "Failed to parse status payload: %s\nRaw: %s" msg raw)
            )
      | Ok [] ->
          if
            Core.Time.Span.( > )
              (Core.Time.diff (Core.Time.now ()) start_time)
              timeout
          then
            Deferred.return (Error "Timed out waiting for node status reports")
          else
            let%bind () = after (Core.Time.Span.of_sec 5.) in
            go ()
      | Ok (hd :: rest) ->
          Deferred.return (Ok (Mina_stdlib.Nonempty_list.init hd rest))
    in
    go ()

  let test_case (test : t) =
    let port = mock_server_port in
    let mock_ref = ref None in
    let process_ref = ref None in
    Monitor.protect
      (fun () ->
        (* 1. Start mock server *)
        let%bind mock = Node_status_mock_server.start ~port in
        mock_ref := Some mock ;
        let%bind () = Node_status_mock_server.health_check ~port () in
        (* 2. Setup and start daemon *)
        let daemon = Daemon.of_config test.config in
        let%bind () = Daemon.Config.generate_keys test.config in
        let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
        let%bind () =
          Mina_automation_fixture.Daemon.generate_random_config daemon
            ledger_file
        in
        let status_url = sprintf "http://localhost:%d/node-status" port in
        let%bind process =
          Daemon.start ~node_status_url:status_url ~simplified_node_stats:false
            daemon
        in
        process_ref := Some process ;
        (* 3. Wait for bootstrap *)
        let%bind result = Daemon.wait_for_node_init process in
        match result with
        | Error e ->
            let () = printf "Error:\n%s\n" (Error.to_string_hum e) in
            let log_file = Daemon.Config.ConfigDirs.mina_log test.config.dirs in
            let%bind logs = Reader.file_contents log_file in
            let () = printf "Daemon logs:\n%s\n" logs in
            let%bind () = Writer.flushed (Lazy.force Writer.stdout) in
            Deferred.return
              (Mina_automation_fixture.Intf.Failed
                 (Error.tag e ~tag:"Bootstrap failed") )
        | Ok () -> (
            (* 4. Poll for status reports *)
            let%map status_result = poll_for_status ~port ~timeout_min:3. in
            (* 5. Validate - if we got statuses, they're already validated by parsing *)
            match status_result with
            | Error msg ->
                Mina_automation_fixture.Intf.Failed (Error.of_string msg)
            | Ok _statuses ->
                Mina_automation_fixture.Intf.Passed ) )
      ~finally:(fun () ->
        let%bind () =
          match !process_ref with
          | None ->
              Deferred.unit
          | Some process -> (
              let%bind stop_result =
                Monitor.try_with (fun () ->
                    Daemon.Client.stop_daemon process.client )
              in
              match stop_result with
              | Ok () ->
                  Deferred.unit
              | Error _exn ->
                  (* Fall back to forcefully killing the daemon; ignore any errors *)
                  let%map _ =
                    Monitor.try_with (fun () ->
                        Daemon.Process.force_kill process )
                  in
                  () )
        in
        match !mock_ref with
        | None ->
            Deferred.unit
        | Some mock ->
            Node_status_mock_server.stop mock )
end

(** Healthcheck integration test: starts a daemon, performs an initial
    readiness check (which may or may not show not-ready depending on
    bootstrap speed), then uses healthcheck_lib to wait for the daemon
    to become ready and verifies all checks pass. *)
module HealthcheckBootstrapLifecycle = struct
  module HC = Mina_healthcheck_lib
  module GC = Mina_graphql_client.Client

  let hc_logger = Logger.create ()

  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let start_daemon (test : t) =
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind () =
      Mina_automation_fixture.Daemon.generate_random_config daemon ledger_file
    in
    let%map _process = Daemon.start daemon in
    Uri.make ~scheme:"http" ~host:"localhost" ~port:test.config.rest_port
      ~path:"/graphql" ()

  (** Check readiness before bootstrap.  In demo-mode with a small ledger the
      node may already be SYNCED by the time GraphQL becomes reachable, so we
      treat "already ready" as acceptable rather than a hard failure. *)
  let check_pre_bootstrap_readiness node_uri =
    let%map pre = GC.get_readiness ~logger:hc_logger node_uri ~min_peers:0 in
    match pre with
    | Error e ->
        Or_error.errorf "pre-bootstrap readiness check errored: %s"
          (Error.to_string_hum e)
    | Ok r when r.ready ->
        [%log' info hc_logger]
          "Pre-bootstrap: node already ready (fast bootstrap in demo mode)" ;
        Ok ()
    | Ok _ ->
        [%log' info hc_logger] "Pre-bootstrap not_ready=true" ;
        Ok ()

  let assert_synced node_uri =
    let open Deferred.Or_error.Let_syntax in
    let%bind ds = GC.get_daemon_status ~logger:hc_logger node_uri in
    [%log' info hc_logger] "Post-bootstrap sync=%s peers=%d"
      (Sync_status.to_string ds.sync_status)
      ds.peer_count ;
    if not (Sync_status.equal ds.sync_status `Synced) then
      Deferred.Or_error.errorf "expected SYNCED, got %s"
        (Sync_status.to_string ds.sync_status)
    else Deferred.Or_error.return ()

  let test_case (test : t) =
    let open Mina_automation_fixture.Intf in
    let run () =
      let open Deferred.Or_error.Let_syntax in
      let%bind node_uri = Deferred.map (start_daemon test) ~f:Or_error.return in
      let%bind _initial =
        HC.wait_for_graphql ~logger:hc_logger node_uri ~timeout:120 ~interval:5
      in
      let%bind () = check_pre_bootstrap_readiness node_uri in
      let%bind _ready =
        HC.wait_for_ready ~logger:hc_logger node_uri ~min_peers:0 ~timeout:300
          ~interval:5
      in
      assert_synced node_uri
    in
    match%map run () with Ok () -> Passed | Error e -> Failed e
end

(** Healthcheck negative test: verifies failure for an unreachable
    daemon AND that the [?deadline] parameter actually bounds the call.
    Without the deadline plumbing through to [exec_graphql_request],
    each call retries 10 times with 30s sleeps and takes ~5 minutes —
    the bug Luis flagged on PR #18746 where [wait --timeout 30] took
    300s instead of 30s. *)
module HealthcheckUnreachable = struct
  module GC = Mina_graphql_client.Client

  let hc_logger = Logger.create ()

  type t = Mina_automation_fixture.Daemon.before_bootstrap

  (* 5s deadline on the inner call, 15s wall-clock ceiling on the test
     itself.  CI hosts can be slow but if this assertion fails it
     means the deadline parameter no longer reaches the retry loop —
     a regression we want to catch loudly, not paper over with a
     bigger margin. *)
  let inner_deadline_secs = 5.0

  let max_wall_clock_secs = 15.0

  let test_case (_test : t) =
    let unreachable_uri = Uri.of_string "http://127.0.0.1:1/graphql" in
    let deadline =
      Time.add (Time.now ()) (Time.Span.of_sec inner_deadline_secs)
    in
    let start = Time.now () in
    let%map result =
      GC.get_sync_status ~deadline ~logger:hc_logger unreachable_uri
    in
    let elapsed = Time.Span.to_sec (Time.diff (Time.now ()) start) in
    match result with
    | Ok _ ->
        Mina_automation_fixture.Intf.Failed
          (Error.of_string "expected failure for unreachable daemon")
    | Error _ when Float.( > ) elapsed max_wall_clock_secs ->
        Mina_automation_fixture.Intf.Failed
          (Error.createf
             "deadline parameter not honored: get_sync_status against an \
              unreachable URI took %.2fs (deadline was %.0fs, wall-clock \
              ceiling %.0fs).  Likely cause: ?deadline is not threaded through \
              to exec_graphql_request's retry loop."
             elapsed inner_deadline_secs max_wall_clock_secs )
    | Error _ ->
        Mina_automation_fixture.Intf.Passed
end

(** Token symbols and zkApp URIs are stored on chain as bytes that need not be
    valid UTF-8, and a GraphQL response must be UTF-8. The genesis ledger gets
    an account whose token symbol is the single byte 0xff and whose zkApp URI
    ends in a 0xff byte, and an account whose token symbol is the valid UTF-8
    text "ÿ" (bytes c3 bf). The account query must give the exact bytes in
    [tokenSymbolBytes.hex] and [zkappUriBytes.hex], the text in [utf8] only
    when the bytes are valid UTF-8, and always valid UTF-8 in [tokenSymbol] and
    [zkappUri]. Both token symbols read "ÿ" in [tokenSymbol]; only the byte
    fields tell them apart. *)
module GraphqlTokenSymbolBytes = struct
  module GC = Mina_graphql_client.Client
  module HC = Mina_healthcheck_lib

  let logger = Logger.create ()

  type t = Mina_automation_fixture.Daemon.before_bootstrap

  let raw_symbol = "\xff"

  let raw_uri = "https://example.com/\xff"

  let raw_uri_hex = "68747470733a2f2f6578616d706c652e636f6d2fff"

  (* "ÿ" as UTF-8: also what [tokenSymbol] shows for the byte 0xff *)
  let text_symbol = "\xc3\xbf"

  let raw_uri_text = "https://example.com/\xc3\xbf"

  (* Two of the generated accounts get the values under test. The config is
     written as bytes, so the daemon reads them as they are. Returns the public
     keys of the raw-byte account and of the text account. *)
  let write_config daemon ledger_file =
    let client = Daemon.client daemon in
    let%map ledger_content = Daemon.Client.test_ledger client ~n:10 in
    let accounts =
      Yojson.Safe.from_string ledger_content
      |> Runtime_config.Accounts.of_yojson |> Result.ok_or_failwith
    in
    let raw_account, text_account, rest =
      match accounts with
      | a :: b :: rest ->
          (a, b, rest)
      | _ ->
          failwith "expected at least two generated accounts"
    in
    let zkapp : Runtime_config.Accounts.Single.Zkapp_account.t =
      { (Runtime_config.Accounts.Single.Zkapp_account.of_zkapp
           Mina_base.Zkapp_account.default )
        with
        zkapp_uri = raw_uri
      }
    in
    let raw_account : Runtime_config.Accounts.Single.t =
      { raw_account with token_symbol = Some raw_symbol; zkapp = Some zkapp }
    in
    let text_account : Runtime_config.Accounts.Single.t =
      { text_account with token_symbol = Some text_symbol }
    in
    let ledger : Runtime_config.Ledger.t =
      { base = Accounts (raw_account :: text_account :: rest)
      ; num_accounts = None
      ; balances = []
      ; hash = None
      ; s3_data_hash = None
      ; name = None
      ; add_genesis_winner = Some true
      }
    in
    Runtime_config.to_yojson (Runtime_config.make ~ledger ())
    |> Yojson.Safe.to_file ledger_file ;
    (raw_account.pk, text_account.pk)

  let show = Option.value_map ~default:"null" ~f:(sprintf "%S")

  let expect ~what ~expected actual =
    if Option.equal String.equal expected actual then Ok ()
    else
      Or_error.errorf "%s: expected %s, got %s" what (show expected)
        (show actual)

  let check_account node_uri ~pk ~symbol_hex ~symbol_utf8 ~uri =
    let open Deferred.Or_error.Let_syntax in
    let account_id =
      Mina_base.Account_id.create
        (Public_key.Compressed.of_base58_check_exn pk)
        Mina_base.Token_id.default
    in
    let%bind obj = GC.get_account_bytes ~logger node_uri ~account_id in
    Deferred.return
    @@
    match obj.account with
    | None ->
        Or_error.errorf "account %s not found" pk
    | Some account ->
        let open Or_error.Let_syntax in
        let%bind () =
          expect ~what:"tokenSymbol" ~expected:(Some text_symbol)
            account.tokenSymbol
        in
        let%bind () =
          expect ~what:"tokenSymbolBytes.hex" ~expected:(Some symbol_hex)
            (Option.map account.tokenSymbolBytes ~f:(fun b -> b.hex))
        in
        let%bind () =
          expect ~what:"tokenSymbolBytes.utf8" ~expected:symbol_utf8
            (Option.bind account.tokenSymbolBytes ~f:(fun b -> b.utf8))
        in
        let uri_text, uri_hex, uri_utf8 =
          match uri with
          | None ->
              (None, None, None)
          | Some (text, hex, utf8) ->
              (Some text, Some hex, utf8)
        in
        let%bind () =
          expect ~what:"zkappUri" ~expected:uri_text account.zkappUri
        in
        let%bind () =
          expect ~what:"zkappUriBytes.hex" ~expected:uri_hex
            (Option.map account.zkappUriBytes ~f:(fun b -> b.hex))
        in
        expect ~what:"zkappUriBytes.utf8" ~expected:uri_utf8
          (Option.bind account.zkappUriBytes ~f:(fun b -> b.utf8))

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind raw_pk, text_pk = write_config daemon ledger_file in
    let%bind process = Daemon.start daemon in
    let node_uri =
      Uri.make ~scheme:"http" ~host:"localhost" ~port:test.config.rest_port
        ~path:"/graphql" ()
    in
    let run () =
      let open Deferred.Or_error.Let_syntax in
      let%bind _ =
        HC.wait_for_graphql ~logger node_uri ~timeout:120 ~interval:5
      in
      let%bind _ =
        HC.wait_for_ready ~logger node_uri ~min_peers:0 ~timeout:300 ~interval:5
      in
      let%bind () =
        check_account node_uri ~pk:raw_pk ~symbol_hex:"ff" ~symbol_utf8:None
          ~uri:(Some (raw_uri_text, raw_uri_hex, None))
      in
      check_account node_uri ~pk:text_pk ~symbol_hex:"c3bf"
        ~symbol_utf8:(Some text_symbol) ~uri:None
    in
    let%bind result = run () in
    let%map () = Daemon.Client.stop_daemon process.client in
    match result with
    | Ok () ->
        Mina_automation_fixture.Intf.Passed
    | Error e ->
        Mina_automation_fixture.Intf.Failed e
end

(** Snarked ledger membership: a node that produces blocks and does its own
    snark work answers [encodedSnarkedLedgerAccountMembership] for every block
    on its best chain, and every answer is a Merkle path from the account to
    that block's snarked ledger hash. *)
module SnarkedLedgerMembership = struct
  module HC = Mina_healthcheck_lib

  let logger = Logger.create ()

  type t = Mina_automation_fixture.Daemon.before_bootstrap

  (* Every account in the genesis ledger; the first one produces blocks and
     does snark work. *)
  let write_config daemon output =
    let client = Daemon.client daemon in
    let%map ledger_content = Daemon.Client.test_ledger client ~n:10 in
    let accounts =
      Yojson.Safe.from_string ledger_content
      |> Runtime_config.Accounts.of_yojson |> Result.ok_or_failwith
    in
    let producer, others =
      match accounts with
      | first :: rest ->
          ( { first with balance = Currency.Balance.of_mina_int_exn 10_000_000 }
          , rest )
      | [] ->
          failwith "No accounts generated"
    in
    let keypair =
      let public_key =
        Public_key.Compressed.of_base58_check_exn producer.pk
        |> Public_key.decompress
        |> Option.value_exn ~message:"Invalid block producer public key"
      in
      let private_key =
        Option.value_exn producer.sk ~message:"Block producer has no key"
        |> Private_key.of_base58_check_exn
      in
      { Keypair.public_key; private_key }
    in
    let ledger : Runtime_config.Ledger.t =
      { base = Accounts (producer :: others)
      ; num_accounts = None
      ; balances = []
      ; hash = None
      ; s3_data_hash = None
      ; name = None
      ; add_genesis_winner = Some true
      }
    in
    let genesis : Runtime_config.Genesis.t =
      { k = None
      ; delta = None
      ; slots_per_epoch = None
      ; slots_per_sub_window = None
      ; grace_period_slots = None
      ; genesis_state_timestamp =
          Some
            ( Time.to_string_iso8601_basic ~zone:Time.Zone.utc
            @@ Time.sub (Time.now ()) (Time.Span.of_sec 10.) )
      }
    in
    (* Short slots: the first ledger proof lands about 200 slots in. *)
    let proof =
      Runtime_config.Proof_keys.make ~block_window_duration_ms:2_000 ()
    in
    Runtime_config.(to_yojson (make ~ledger ~genesis ~proof ()))
    |> Yojson.Safe.to_file output ;
    ( keypair
    , List.map (producer :: others)
        ~f:(fun (account : Runtime_config.Accounts.Single.t) -> account.pk) )

  (* GraphQL over HTTP, so the test reads the scalars exactly as a client
     such as a light node would. *)
  let graphql node_uri ~query ~variables =
    let body =
      `Assoc [ ("query", `String query); ("variables", variables) ]
      |> Yojson.Safe.to_string |> Cohttp_async.Body.of_string
    in
    let headers =
      Cohttp.Header.of_list [ ("Content-Type", "application/json") ]
    in
    let%bind _response, body =
      Cohttp_async.Client.post ~headers ~body node_uri
    in
    let%map body = Cohttp_async.Body.to_string body in
    let json = Yojson.Safe.from_string body in
    match Yojson.Safe.Util.member "errors" json with
    | `Null ->
        Ok (Yojson.Safe.Util.member "data" json)
    | errors ->
        Or_error.errorf "GraphQL error: %s" (Yojson.Safe.to_string errors)

  type block = { state_hash : string; snarked_ledger_hash : string }

  let best_chain node_uri =
    let open Deferred.Or_error.Let_syntax in
    let%map data =
      graphql node_uri ~variables:`Null
        ~query:
          "{ bestChain { stateHash protocolState { blockchainState { \
           snarkedLedgerHash } } } }"
    in
    Yojson.Safe.Util.(
      member "bestChain" data |> to_list
      |> List.map ~f:(fun block ->
             { state_hash = member "stateHash" block |> to_string
             ; snarked_ledger_hash =
                 member "protocolState" block
                 |> member "blockchainState" |> member "snarkedLedgerHash"
                 |> to_string
             } ))

  (* The root the account and its path imply, for comparison with the
     block's snarked ledger hash. *)
  let implied_root membership =
    let open Yojson.Safe.Util in
    let field json = Mina_base.Zkapp_basic.F.of_string (to_string json) in
    let account =
      member "account" membership
      |> to_string |> Base64.decode_exn
      |> Binable.of_string (module Mina_base.Account.Binable_arg.Stable.Latest)
    in
    let leaf =
      Mina_base.Ledger_hash.of_digest (Mina_base.Account.digest account)
    in
    let root, _height =
      member "merklePath" membership
      |> to_list
      |> List.fold ~init:(leaf, 0) ~f:(fun (acc, height) element ->
             let hash =
               match (member "left" element, member "right" element) with
               | (`String _ as h), `Null ->
                   Mina_base.Ledger_hash.merge ~height acc
                     (Mina_base.Ledger_hash.of_hash (field h))
               | `Null, (`String _ as h) ->
                   Mina_base.Ledger_hash.merge ~height
                     (Mina_base.Ledger_hash.of_hash (field h))
                     acc
               | _ ->
                   failwith "Merkle path element is neither left nor right"
             in
             (hash, height + 1) )
    in
    (account, root)

  let check_block node_uri ~public_keys block =
    let open Deferred.Or_error.Let_syntax in
    let%bind data =
      graphql node_uri
        ~variables:
          (`Assoc
            [ ( "accounts"
              , `List
                  (List.map public_keys ~f:(fun pk ->
                       `Assoc [ ("publicKey", `String pk) ] ) ) )
            ; ("stateHash", `String block.state_hash)
            ] )
        ~query:
          "query ($accounts: [AccountInput!]!, $stateHash: String!) { \
           encodedSnarkedLedgerAccountMembership(accountInfos: $accounts, \
           stateHash: $stateHash) { account merklePath { left right } } }"
    in
    let memberships =
      Yojson.Safe.Util.(
        member "encodedSnarkedLedgerAccountMembership" data |> to_list)
    in
    let expected =
      Mina_base.Ledger_hash.of_base58_check_exn block.snarked_ledger_hash
    in
    if List.length memberships <> List.length public_keys then
      Deferred.Or_error.errorf "Block %s: asked for %d accounts, got %d"
        block.state_hash (List.length public_keys) (List.length memberships)
    else
      Deferred.return @@ Or_error.all_unit
      @@ List.map2_exn public_keys memberships ~f:(fun pk membership ->
             let account, root = implied_root membership in
             if
               not
                 (Public_key.Compressed.equal account.public_key
                    (Public_key.Compressed.of_base58_check_exn pk) )
             then
               Or_error.errorf "Block %s: asked for %s, got another account"
                 block.state_hash pk
             else if not (Mina_base.Ledger_hash.equal root expected) then
               Or_error.errorf
                 "Block %s: the path for %s leads to %s, not the snarked \
                  ledger %s"
                 block.state_hash pk
                 (Mina_base.Ledger_hash.to_base58_check root)
                 block.snarked_ledger_hash
             else Ok () )

  let distinct_snarked_ledgers chain =
    List.map chain ~f:(fun block -> block.snarked_ledger_hash)
    |> List.dedup_and_sort ~compare:String.compare
    |> List.length

  (* Wait until the best chain spans at least two snarked ledgers, so some
     blocks' snarked ledgers are ahead of the frontier's root. *)
  let rec wait_for_proofs node_uri ~deadline =
    let open Deferred.Or_error.Let_syntax in
    let%bind chain = best_chain node_uri in
    if distinct_snarked_ledgers chain >= 2 then return chain
    else if Time.( >= ) (Time.now ()) deadline then
      Deferred.Or_error.errorf
        "The best chain (%d blocks) still has one snarked ledger"
        (List.length chain)
    else
      let%bind () =
        Deferred.map (after (Time.Span.of_sec 10.)) ~f:Or_error.return
      in
      wait_for_proofs node_uri ~deadline

  let test_case (test : t) =
    let daemon = Daemon.of_config test.config in
    let%bind () = Daemon.Config.generate_keys test.config in
    let ledger_file = test.config.dirs.conf ^/ "daemon.json" in
    let%bind keypair, public_keys = write_config daemon ledger_file in
    let key_path = test.config.dirs.conf ^/ "bp-key" in
    let%bind () =
      Secrets.Keypair.write_exn keypair ~privkey_path:key_path
        ~password:(lazy (Deferred.return (Bytes.of_string "naughty blue worm")))
    in
    let producer =
      Public_key.compress keypair.public_key
      |> Public_key.Compressed.to_base58_check
    in
    let%bind process =
      Daemon.start ~block_producer_key:key_path ~snark_worker_key:producer
        daemon
    in
    (* The daemon logs to its stdout for the whole run; keep reading it so a
       full pipe doesn't block the daemon. *)
    don't_wait_for (Reader.drain (Process.stdout process.process)) ;
    don't_wait_for (Reader.drain (Process.stderr process.process)) ;
    let node_uri =
      Uri.make ~scheme:"http" ~host:"localhost" ~port:test.config.rest_port
        ~path:"/graphql" ()
    in
    let run () =
      let open Deferred.Or_error.Let_syntax in
      let%bind _ =
        HC.wait_for_graphql ~logger node_uri ~timeout:120 ~interval:5
      in
      let%bind _ =
        HC.wait_for_ready ~logger node_uri ~min_peers:0 ~timeout:300 ~interval:5
      in
      let%bind chain =
        wait_for_proofs node_uri
          ~deadline:(Time.add (Time.now ()) (Time.Span.of_min 20.))
      in
      [%log info] "Checking %d blocks spanning %d snarked ledgers"
        (List.length chain)
        (distinct_snarked_ledgers chain) ;
      Deferred.Or_error.List.iter chain ~how:`Sequential
        ~f:(check_block node_uri ~public_keys)
    in
    let%bind result = run () in
    let%map () = Daemon.Client.stop_daemon process.client in
    match result with
    | Ok () ->
        Mina_automation_fixture.Intf.Passed
    | Error e ->
        Mina_automation_fixture.Intf.Failed e
end

let () =
  let open Alcotest in
  run "Test commadline."
    [ ( "new-background"
      , [ test_case "The mina daemon works in background mode" `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (BackgroundMode) ) )
        ] )
    ; ( "restart"
      , [ test_case "The mina daemon recovers from crash" `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (DaemonRecover) ) )
        ] )
    ; ( "ledger-hash"
      , [ test_case "The mina ledger hash evaluates correctly" `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (LedgerHash) ) )
        ] )
    ; ( "ledger-currency"
      , [ test_case "The mina ledger currency evaluates correctly" `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (LedgerCurrency) ) )
        ] )
    ; ( "ledger-export-snarked-ledger"
      , [ test_case "The mina ledger export snarked-ledger outputs valid JSON"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (ExportSnarkedLedger) ) )
        ] )
    ; ( "advanced-print-signature-kind"
      , [ test_case "The mina cli prints correct signature kind" `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (AdvancedPrintSignatureKind) ) )
        ] )
    ; ( "advanced-compile-time-constants"
      , [ test_case
            "The mina cli does not print log when printing compile time \
             constants"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (AdvancedCompileTimeConstants) ) )
        ] )
    ; ( "advanced-constraint-system-digests"
      , [ test_case
            "The mina cli does not print log when printing constrain system \
             digests"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (AdvancedConstraintSystemDigests) ) )
        ] )
    ; ( "auto-hardfork-config-generation"
      , [ test_case
            "The mina daemon automatically generates hardfork config and shuts \
             down"
            `Slow
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (AutoHardforkConfigGeneration) ) )
        ] )
    ; ( "hardfork-state-dir-mismatch"
      , [ test_case
            "The mina daemon fails when MINA_HARDFORK_STATE_DIR mismatches \
             config dir"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (HardforkStateDirMismatch) ) )
        ] )
    ; ( "misconfigured-wallet-crash-log"
      , [ test_case
            "The mina daemon logs structured metadata for a misconfigured \
             wallet"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (MisconfiguredWalletCrashLog) ) )
        ] )
    ; ( "config-file-override"
      , [ test_case "Multiple --config-file flags merge/override configs" `Slow
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (ConfigFileOverride) ) )
        ] )
    ; ( "peer-list-url-invalid-scheme"
      , [ test_case
            "The mina daemon rejects --peer-list-url with invalid scheme \
             (ftp://)"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (PeerListUrlInvalidScheme) ) )
        ] )
    ; ( "peer-list-url-no-scheme"
      , [ test_case
            "The mina daemon rejects --peer-list-url without http/https scheme"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (PeerListUrlNoScheme) ) )
        ] )
    ; ( "peer-list-url-valid-https"
      , [ test_case
            "The mina daemon accepts --peer-list-url with valid https:// URL"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (PeerListUrlValidHttps) ) )
        ] )
    ; ( "peer-list-url-http-warning"
      , [ test_case
            "The mina daemon warns when --peer-list-url uses http:// instead \
             of https://"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (PeerListUrlHttpWarning) ) )
        ] )
    ; ( "node-status-report"
      , [ test_case
            "The mina daemon sends node status reports to configured URL" `Slow
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (NodeStatusReport) ) )
        ] )
    ; ( "graphql-token-symbol-bytes"
      , [ test_case
            "GraphQL returns token symbols and zkApp URIs as exact bytes and \
             as UTF-8"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (GraphqlTokenSymbolBytes) ) )
        ] )
    ; ( "healthcheck"
      , [ test_case "Healthcheck lifecycle: readiness check then wait for ready"
            `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (HealthcheckBootstrapLifecycle) ) )
        ] )
    ; ( "snarked-ledger-membership"
      , [ test_case
            "GraphQL proves accounts against the snarked ledger of every block \
             on the best chain"
            `Slow
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (SnarkedLedgerMembership) ) )
        ] )
    ; ( "healthcheck-unreachable"
      , [ test_case "Healthcheck reports failure for unreachable daemon" `Quick
            (Mina_automation_runner.Runner.run_blocking
               ( module Mina_automation_fixture.Daemon
                        .Make_FixtureWithoutBootstrap
                          (HealthcheckUnreachable) ) )
        ] )
    ]
