(* auditor.ml -- run the audit of the archive: all its checks, or only the
   one that finds the next missing block *)

open Core
open Async
module Audit = Missing_blocks_audit_lib.Audit

type missing_parent = { hash : string; height : int } [@@deriving equal]

(* The first block in [missing_blocks]. *)
let first_missing_parent (missing_blocks : Audit.missing_block list) =
  Option.map (List.hd missing_blocks) ~f:(fun missing ->
      { hash = missing.parent_hash; height = missing.parent_height } )

(* The reason of an audit that could not finish. *)
let reason ({ message; error } : Audit.failure) =
  sprintf "The audit failed: %s: %s" message error

(* Finds the missing blocks in the database of [pool] and returns the first
   missing parent. Only this check of the audit runs: the recovery repairs
   no other problem of the archive, and the queries of the other checks
   would run again after each restored block. A check that cannot finish is
   an [Error] with the reason. *)
let check ~logger ~pool =
  Deferred.Result.map_error (Audit.missing_blocks ~logger ~pool) ~f:reason
  |> Deferred.Result.map ~f:first_missing_parent

(* Runs every check of the audit on the database of [pool] and returns the
   report. An audit that cannot finish is an [Error] with the reason. *)
let audit ~logger ~pool =
  Deferred.Result.map_error (Audit.run ~logger ~pool) ~f:reason
