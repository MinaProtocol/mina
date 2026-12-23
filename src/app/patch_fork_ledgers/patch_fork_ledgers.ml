(* Converts the fork config and ledgers that a daemon of the latest release
   writes for a hard fork to the current account format. *)

open Core
open Async
open Mina_base
module Ledger_db = Mina_ledger.Ledger.Db

let released_filename =
  Genesis_ledger_helper.Ledger.hash_filename
    ~account_hash:
      (Bin_prot.Writer.to_string Released_ledger.Account.bin_writer_t
         Released_ledger.Account.empty )

let with_temp_dir f =
  Mina_stdlib_unix.File_system.with_temp_dir ~f
    (Filename.temp_dir_name ^/ "patch_fork_ledgers")

let read_accounts ~depth ~root_hash tar_file =
  with_temp_dir (fun directory_name ->
      let%map (_ : string) =
        Process.run_exn ~prog:"tar"
          ~args:[ "-xzf"; tar_file; "-C"; directory_name ]
          ()
      in
      let db = Released_ledger.Db.create ~directory_name ~depth () in
      let accounts =
        List.mapi (Released_ledger.Db.to_list_sequential db) ~f:Tuple2.create
      in
      Released_ledger.Db.close db ;
      Released_ledger.migrate ~depth ~expected_root:root_hash accounts
      |> Or_error.tag ~tag:tar_file |> Or_error.ok_exn )

let write_ledger ~logger ~depth ~target_dir ~ledger_name_prefix accounts =
  with_temp_dir (fun directory_name ->
      let db = Ledger_db.create ~directory_name ~depth () in
      Released_ledger.set_accounts db accounts ;
      let root_hash = Ledger_db.merkle_root db in
      Ledger_db.close db ;
      let%bind tar_file =
        Genesis_ledger_helper.Ledger.generate_tar_stable ~logger ~target_dir
          ~ledger_name_prefix ~root_hash ~ledger_dirname:directory_name ()
        >>| Or_error.ok_exn
      in
      let%map s3_data_hash = Genesis_ledger_helper.sha3_hash tar_file in
      [ ("hash", `String (Ledger_hash.to_base58_check root_hash))
      ; ("s3_data_hash", `String s3_data_hash)
      ] )

let rec update_member path ~f (json : Yojson.Safe.t) =
  match (path, json) with
  | [], _ ->
      f json
  | key :: path, `Assoc fields ->
      let%map fields =
        Deferred.List.map fields ~f:(fun (name, value) ->
            if String.equal name key then
              let%map value = update_member path ~f value in
              (name, value)
            else return (name, value) )
      in
      `Assoc fields
  | key :: _, _ ->
      failwithf "no object to find %s in" key ()

let replace_fields replacements json =
  `Assoc
    (List.map (Yojson.Safe.Util.to_assoc json) ~f:(fun (name, value) ->
         ( name
         , List.Assoc.find replacements name ~equal:String.equal
           |> Option.value ~default:value ) ) )

let main ~input_dir ~output_dir () =
  let (module G) = Genesis_constants.profiled () in
  let depth = G.constraint_constants.ledger_depth in
  let logger = Logger.create () in
  let target_dir = output_dir ^/ "genesis" in
  let%bind () = Unix.mkdir ~p:() target_dir in
  let convert =
    Memo.general
      ~hashable:
        (Hashtbl.Hashable.of_key
           ( module struct
             type t = string * string [@@deriving compare, hash, sexp]
           end ) )
      (fun (ledger_name_prefix, hash) ->
        input_dir ^/ "genesis" ^/ released_filename hash ~ledger_name_prefix
        |> read_accounts ~depth
             ~root_hash:(Ledger_hash.of_base58_check_exn hash)
        >>= write_ledger ~logger ~depth ~target_dir ~ledger_name_prefix )
  in
  let patch ledger_name_prefix path config =
    update_member path config ~f:(fun ledger ->
        let hash = Yojson.Safe.Util.(member "hash" ledger |> to_string) in
        let%map replacements = convert (ledger_name_prefix, hash) in
        replace_fields replacements ledger )
  in
  Yojson.Safe.from_file (input_dir ^/ "daemon.json")
  |> patch "genesis_ledger" [ "ledger" ]
  >>= patch "epoch_ledger" [ "epoch_data"; "staking" ]
  >>= patch "epoch_ledger" [ "epoch_data"; "next" ]
  >>| Yojson.Safe.to_file (output_dir ^/ "daemon.json")

let () =
  Command.async
    ~summary:
      "Convert the hard fork config of a released daemon to the current \
       account format"
    (let%map_open.Command input_dir =
       flag "--input-dir" (required string)
         ~doc:"DIR hard fork config directory written by the released daemon"
     and output_dir =
       flag "--output-dir" (required string)
         ~doc:"DIR where to write the converted hard fork config"
     in
     main ~input_dir ~output_dir )
  |> Command.run
