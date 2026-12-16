(** Patches archive data that the latest release wrote, so that tests of the
    current code can replay it: gives the blocks the ledger hashes that their
    ledgers have in the current account format. *)

open Core
open Async
open Mina_base
open Mina_automation
module Ledger = Mina_ledger.Ledger
module Protocol_state = Mina_state.Protocol_state

type block =
  { state_hash : State_hash.t
  ; parent_hash : State_hash.t
  ; ledger_hash : Ledger_hash.t
  ; accounts_accessed : (int * Account.Stable.V3.t) list
  }

let read_block file =
  match
    Yojson.Safe.from_file file |> Mina_block.Precomputed.Versioned.of_yojson
  with
  | Ok (V4 block as versioned) ->
      { state_hash =
          (Mina_block.Precomputed.Versioned.state_hashes versioned).state_hash
      ; parent_hash = Protocol_state.previous_state_hash block.protocol_state
      ; ledger_hash =
          (Protocol_state.blockchain_state block.protocol_state)
            .staged_ledger_hash |> Staged_ledger_hash.ledger_hash
      ; accounts_accessed = block.accounts_accessed
      }
  | Ok versioned ->
      failwithf "%s: block has version %d, not the released version 4" file
        (Mina_block.Precomputed.Versioned.version versioned)
        ()
  | Error e ->
      failwithf "%s: %s" file e ()

let genesis_accounts ~constraint_constants network_data =
  let config =
    Network_data.replayer_input_file_path network_data
    |> Yojson.Safe.from_file
    |> Yojson.Safe.Util.member "genesis_ledger"
    |> Runtime_config.Ledger.of_yojson |> Result.ok_or_failwith
  in
  let%map packed, _, _ =
    Genesis_ledger_helper.Ledger.load ~proof_level:Full
      ~genesis_dir:Cache_dir.autogen_path ~logger:(Logger.null ())
      ~constraint_constants ~genesis_backing_type:Stable_db config
    >>| Or_error.ok_exn
  in
  let ledger = Lazy.force (Genesis_ledger.Packed.t packed) in
  Ledger.foldi ledger ~init:Int.Map.empty ~f:(fun addr accounts account ->
      Map.set accounts ~key:(Ledger.Addr.to_int addr)
        ~data:(Released_ledger.Account.of_untouched_account account) )

let current_ledger_hash ~depth { state_hash; ledger_hash; _ } accounts =
  let accounts =
    Released_ledger.migrate ~depth ~expected_root:ledger_hash
      (Map.to_alist accounts)
    |> Or_error.tag ~tag:(State_hash.to_base58_check state_hash)
    |> Or_error.ok_exn
  in
  Ledger.Db.with_ledger ~depth ~f:(fun db ->
      Released_ledger.set_accounts db accounts ;
      Ledger.Db.merkle_root db )

let read_blocks network_data =
  Mina_stdlib_unix.File_system.with_temp_dir
    (Filename.temp_dir_name ^/ "released_fixture") ~f:(fun dir ->
      let%map files = Network_data.untar_precomputed_blocks network_data dir in
      List.filter files ~f:(String.is_suffix ~suffix:".json")
      |> List.map ~f:(fun file -> read_block (dir ^/ file)) )

let patch_sql network_data =
  let (module G) = Genesis_constants.profiled () in
  let constraint_constants = G.constraint_constants in
  let genesis_block =
    read_block (Network_data.genesis_block_path network_data)
  in
  let%bind blocks = read_blocks network_data in
  let%map genesis_accounts =
    genesis_accounts ~constraint_constants network_data
  in
  let blocks = genesis_block :: blocks in
  let blocks_by_hash =
    List.map blocks ~f:(fun block -> (block.state_hash, block))
    |> State_hash.Map.of_alist_exn
  in
  let rec accounts_after block =
    if State_hash.equal block.state_hash genesis_block.state_hash then
      genesis_accounts
    else
      let parent = Map.find_exn blocks_by_hash block.parent_hash in
      List.fold block.accounts_accessed ~init:(accounts_after parent)
        ~f:(fun accounts (key, data) -> Map.set accounts ~key ~data)
  in
  List.map blocks ~f:(fun block ->
      sprintf "UPDATE blocks SET ledger_hash = '%s' WHERE state_hash = '%s';\n"
        ( current_ledger_hash ~depth:constraint_constants.ledger_depth block
            (accounts_after block)
        |> Ledger_hash.to_base58_check )
        (State_hash.to_base58_check block.state_hash) )
  |> String.concat

(** Patches the blocks of [network_data] in the database that [connection] and
    [db] give. *)
let patch_db ~connection ?db network_data =
  let%bind sql = patch_sql network_data in
  let script = Filename.temp_file "patch_archive_fixture" ".sql" in
  let%bind () = Writer.save script ~contents:sql in
  let%bind () =
    Psql.run_script_or_error ~connection ?db script >>| Or_error.ok_exn
  in
  Unix.unlink script
