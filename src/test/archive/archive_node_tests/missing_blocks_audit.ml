open Async
open Core
open Mina_automation
module Audit = Missing_blocks_guardian_lib.Audit
module Auditor = Missing_blocks_guardian_lib.Auditor

(**
 * The audit of an archive database on real databases: the library, the
 * missing-blocks check that the recovery of [mina-missing-blocks-guardian]
 * runs, and the program [mina-missing-blocks-guardian audit] with its exit
 * code.
 *
 * Databases that the audit cannot read:
 *
 * - a database with no schema: the first query fails;
 * - the schema with no block, and an archive whose blocks are all pending:
 *   the audit finds no canonical genesis or fork block and fails.
 *
 * Each failure must be an [Error] and an exit code of 1, so that no program
 * reports an archive it could not read as healthy.
 *
 * Databases that the audit can read, each one a copy of the sample archive
 * whose chain statuses are set from the parent links of its highest block:
 *
 * - no other change: no problem, exit code 0;
 * - one parent link removed: that parent is missing, and the canonical
 *   chain is shorter than the height of its highest block;
 * - one orphaned block set to pending: a pending block below the highest
 *   canonical block;
 * - one block of the canonical chain set to orphaned: an invalid status on
 *   the canonical chain.
 *
 * The exit code of the program must be the code of the report: one bit for
 * each problem.
 *)

type t = Mina_automation_fixture.Archive.before_bootstrap

let logger = Logger.create ()

let connect uri =
  match Mina_caqti.connect_pool (Uri.of_string uri) with
  | Ok pool ->
      pool
  | Error err ->
      failwithf "Cannot connect to %s: %s" uri (Caqti_error.show err) ()

let sql ~uri command =
  Psql.run_command ~connection:(Psql.Conn_str uri) command
  >>| Or_error.ok_exn |> Deferred.ignore_m

let query ~uri command =
  Psql.run_command ~connection:(Psql.Conn_str uri) command >>| Or_error.ok_exn

(* The exit code of [mina-missing-blocks-guardian audit] on [uri] must be
   [expected]. *)
let expect_exit_code ~name ~uri expected =
  let%map exit_code =
    Missing_blocks_guardian.audit_exit_code Missing_blocks_guardian.default
      ~archive_uri:(Uri.of_string uri)
  in
  if exit_code <> expected then
    failwithf
      "%s: mina-missing-blocks-guardian audit exited with %d, expected %d" name
      exit_code expected ()

(* The audit, the missing-blocks check and the program must all fail: the
   first two with [message], the program with the exit code 1. *)
let expect_failure ~name ~uri ~message =
  let pool = connect uri in
  let%bind () =
    match%map Audit.run ~logger ~pool with
    | Ok _ ->
        failwithf "%s: the audit succeeded, expected \"%s\"" name message ()
    | Error failure ->
        if not (String.equal failure.message message) then
          failwithf "%s: the audit failed with \"%s: %s\", expected \"%s\"" name
            failure.message failure.error message ()
  in
  let%bind () =
    match%map Auditor.check ~logger ~pool with
    | Ok _ ->
        failwithf "%s: the check succeeded, expected \"%s\"" name message ()
    | Error reason ->
        let prefix = sprintf "The audit failed: %s: " message in
        if not (String.is_prefix reason ~prefix) then
          failwithf "%s: the check failed with \"%s\", expected \"%s...\"" name
            reason prefix ()
  in
  expect_exit_code ~name ~uri 1

type expected =
  { missing : Auditor.missing_parent option
  ; pending_blocks_below_canonical : bool
  ; chain_length_differs : bool
  ; chain_status_invalid : bool
  ; exit_code : int
  }

let no_problem =
  { missing = None
  ; pending_blocks_below_canonical = false
  ; chain_length_differs = false
  ; chain_status_invalid = false
  ; exit_code = 0
  }

(* The audit must succeed with the report [expected], the missing-blocks
   check must find the same first missing parent, and the program must exit
   with the code of that report. *)
let expect_report ~name ~uri expected =
  let pool = connect uri in
  let show = function
    | None ->
        "none"
    | Some { Auditor.hash; height } ->
        sprintf "%s at height %d" hash height
  in
  let expect_missing ~by found =
    if not (Option.equal Auditor.equal_missing_parent found expected.missing)
    then
      failwithf "%s: the %s found the missing parent %s, expected %s" name by
        (show found) (show expected.missing) ()
  in
  let expect_flag ~what found expected =
    if not (Bool.equal found expected) then
      failwithf "%s: the audit reported %s as %b, expected %b" name what found
        expected ()
  in
  let%bind () =
    match%map Audit.run ~logger ~pool with
    | Ok report ->
        expect_missing ~by:"audit"
          (Auditor.first_missing_parent report.missing_blocks) ;
        expect_flag ~what:"pending blocks below the highest canonical block"
          report.pending_blocks_below_canonical
          expected.pending_blocks_below_canonical ;
        expect_flag ~what:"a difference in the length of the canonical chain"
          report.chain_length_differs expected.chain_length_differs ;
        expect_flag ~what:"an invalid status on the canonical chain"
          report.chain_status_invalid expected.chain_status_invalid ;
        if Audit.exit_code report <> expected.exit_code then
          failwithf "%s: the exit code of the report is %d, expected %d" name
            (Audit.exit_code report) expected.exit_code ()
    | Error failure ->
        failwithf "%s: the audit failed: %s: %s" name failure.message
          failure.error ()
  in
  let%bind () =
    match%map Auditor.check ~logger ~pool with
    | Ok found ->
        expect_missing ~by:"check" found
    | Error reason ->
        failwithf "%s: the check failed: %s" name reason ()
  in
  expect_exit_code ~name ~uri expected.exit_code

let no_canonical_genesis = "Error getting genesis or first fork block height"

(* Makes the blocks on the parent links of the highest block canonical and
   every other block orphaned. *)
let set_chain_statuses_from_highest_block =
  {sql| WITH RECURSIVE chain AS (
          (SELECT id, parent_id FROM blocks ORDER BY height DESC, id LIMIT 1)
          UNION ALL
          SELECT b.id, b.parent_id FROM blocks b
          INNER JOIN chain ON b.id = chain.parent_id)
        UPDATE blocks SET chain_status =
          CASE WHEN id IN (SELECT id FROM chain)
               THEN 'canonical'::chain_status_type
               ELSE 'orphaned'::chain_status_type END |sql}

let test_case (test_data : t) =
  (* The server of the database that the fixture made. *)
  let postgres_uri =
    Uri.with_path (Uri.of_string test_data.config.postgres_uri) ""
    |> Uri.to_string
  in
  let connection = Psql.Conn_str postgres_uri in
  let%bind no_schema =
    Psql.create_empty_random_db ~connection ~prefix:"audit_no_schema"
  in
  let%bind () =
    expect_failure ~name:"no schema"
      ~uri:(postgres_uri ^ "/" ^ no_schema)
      ~message:"Error getting missing blocks"
  in
  (* The fixture made this database with the schema and no block. *)
  let%bind () =
    expect_failure ~name:"no block" ~uri:test_data.config.postgres_uri
      ~message:no_canonical_genesis
  in
  (* A copy of the sample archive in which the audit finds no problem. *)
  let healthy_archive ~prefix =
    let%bind db = Psql.create_empty_random_db ~connection ~prefix in
    let%bind _ =
      Psql.run_script ~connection ~db
        (Network_data.init_script_path test_data.network_data)
    in
    let uri = postgres_uri ^ "/" ^ db in
    let%map () = sql ~uri set_chain_statuses_from_highest_block in
    uri
  in
  let%bind uri = healthy_archive ~prefix:"audit_healthy" in
  let%bind () = expect_report ~name:"healthy archive" ~uri no_problem in
  (* A canonical block in the middle of the chain. *)
  let%bind height =
    query ~uri "SELECT (MIN(height) + MAX(height)) / 2 FROM blocks"
    >>| Int.of_string
  in
  let middle_block =
    sprintf "height = %d AND chain_status = 'canonical'" height
  in
  (* Remove the link of that block to its parent, as if the archive lacked
     the parent. The canonical chain then ends at that block. *)
  let%bind uri = healthy_archive ~prefix:"audit_missing" in
  let%bind parent_hash =
    query ~uri (sprintf "SELECT parent_hash FROM blocks WHERE %s" middle_block)
  in
  let%bind () =
    sql ~uri
      (sprintf "UPDATE blocks SET parent_id = NULL WHERE %s" middle_block)
  in
  let%bind () =
    expect_report ~name:"one parent link removed" ~uri
      { no_problem with
        missing = Some { hash = parent_hash; height = height - 1 }
      ; chain_length_differs = true
      ; exit_code = 1 lor 4
      }
  in
  let%bind uri = healthy_archive ~prefix:"audit_pending" in
  let orphaned_below_highest =
    "chain_status = 'orphaned' AND height < (SELECT MAX(height) FROM blocks)"
  in
  let%bind orphaned =
    query ~uri
      (sprintf "SELECT COUNT(*) FROM blocks WHERE %s" orphaned_below_highest)
    >>| Int.of_string
  in
  if orphaned = 0 then
    failwith
      "The sample archive has no orphaned block below its highest block, so \
       the test cannot make a pending block there" ;
  let%bind () =
    sql ~uri
      (sprintf
         "UPDATE blocks SET chain_status = 'pending' WHERE id = (SELECT \
          MIN(id) FROM blocks WHERE %s)"
         orphaned_below_highest )
  in
  let%bind () =
    expect_report ~name:"one pending block below the highest canonical block"
      ~uri
      { no_problem with pending_blocks_below_canonical = true; exit_code = 2 }
  in
  let%bind uri = healthy_archive ~prefix:"audit_status" in
  let%bind () =
    sql ~uri
      (sprintf "UPDATE blocks SET chain_status = 'orphaned' WHERE %s"
         middle_block )
  in
  let%bind () =
    expect_report ~name:"one orphaned block on the canonical chain" ~uri
      { no_problem with chain_status_invalid = true; exit_code = 8 }
  in
  let%bind () = sql ~uri "UPDATE blocks SET chain_status = 'pending'" in
  let%map () =
    expect_failure ~name:"no canonical block" ~uri ~message:no_canonical_genesis
  in
  Mina_automation_fixture.Intf.Passed
