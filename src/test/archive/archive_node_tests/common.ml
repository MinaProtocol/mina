open Async
open Core
open Mina_automation

(** Assert that the replayer runs successfully against the latest block in the archive.

  This function queries the archive database to find the latest state hash,
  then runs the replayer with the specified input configuration file against
  that target state hash. It verifies that the output ledger's target epoch
  ledgers state hash matches the latest state hash from the database.

  The blocks get current ledger hashes first, see [Released_fixture].

  @param network_data The released archive data that the archive holds
  @param archive_uri URI connection string for the archive database
  @param output Output directory path where the ledger will be written
  @return Unit deferred that completes when assertion passes *)
let assert_replayer_run_against_last_block ~network_data archive_uri output =
  let connection = Psql.Conn_str archive_uri in
  let%bind () = Released_fixture.patch_db ~connection network_data in
  let%bind latest_state_hash =
    Psql.run_command ~connection
      "SELECT state_hash FROM blocks ORDER BY id DESC LIMIT 1"
  in
  let latest_state_hash =
    match latest_state_hash with
    | Ok hash ->
        hash
    | Error err ->
        failwith
          ("Failed to query latest state hash: " ^ Error.to_string_hum err)
  in
  let output_ledger = output ^/ "output_ledger.json" in
  let replayer = Replayer.default in
  let%map replayer_output =
    Replayer.run replayer ~archive_uri
      ~input_config:(Network_data.replayer_input_file_path network_data)
      ~target_state_hash:latest_state_hash ~interval_checkpoint:10
      ~output_ledger ()
  in
  print_endline replayer_output ;
  let output_ledger = Replayer.Output.of_json_file_exn output_ledger in
  assert (
    String.equal output_ledger.target_epoch_ledgers_state_hash latest_state_hash )

(** Unpack precomputed blocks from a source archive to a temporary directory.

  This function extracts precomputed blocks from a tar archive into the specified
  temporary directory and filters the results to only include JSON files.

  @param temp_dir Temporary directory path where blocks will be extracted
  @param source Source path of the tar archive containing precomputed blocks
  @return Deferred list of file paths to extracted JSON block files *)
let unpack_precomputed_blocks ~temp_dir source =
  let%map precomputed_blocks =
    Network_data.untar_precomputed_blocks source temp_dir
  in
  List.map precomputed_blocks ~f:(fun file -> temp_dir ^/ file)
  |> List.filter ~f:(String.is_suffix ~suffix:".json")
