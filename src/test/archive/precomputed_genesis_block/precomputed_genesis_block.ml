open Core
open Async

let main ~config_file ~output_file () =
  let logger = Logger.null () in
  let (module G) = Genesis_constants.profiled () in
  let runtime_config =
    Yojson.Safe.from_file config_file
    |> Runtime_config.of_yojson |> Result.ok_or_failwith
  in
  let%bind precomputed_values =
    Genesis_ledger_helper.init_from_config_file ~logger
      ~proof_level:G.proof_level ~genesis_constants:G.genesis_constants
      ~constraint_constants:G.constraint_constants ~cli_proof_level:None
      runtime_config
    >>| Or_error.ok_exn
  in
  let block, _ = Mina_block.genesis ~precomputed_values in
  let staged_ledger =
    Staged_ledger.create_exn ~constraint_constants:G.constraint_constants
      ~ledger:
        (Lazy.force (Precomputed_values.genesis_ledger precomputed_values))
  in
  let scheduled_time =
    With_hash.data block |> Mina_block.header
    |> Mina_block.Header.protocol_state
    |> Mina_state.Protocol_state.blockchain_state
    |> Mina_state.Blockchain_state.timestamp
  in
  let precomputed =
    Mina_block.Precomputed.of_block ~logger
      ~constraint_constants:G.constraint_constants ~scheduled_time
      ~staged_ledger ~accounts_created:[] block
  in
  Writer.save output_file
    ~contents:
      ( Yojson.Safe.to_string
          (Mina_block.Precomputed.Versioned.to_yojson
             (Mina_block.Precomputed.Versioned.of_latest precomputed) )
      ^ "\n" )

let () =
  Command_unix.run
    (Command.async
       ~summary:
         "Write the genesis block of a runtime config as a versioned \
          precomputed block"
       (let%map_open.Command config_file =
          flag "--config-file" ~doc:"PATH Runtime config (daemon.json)"
            (required string)
        and output_file =
          flag "--output" ~doc:"PATH File to write the block to"
            (required string)
        in
        main ~config_file ~output_file ) )
