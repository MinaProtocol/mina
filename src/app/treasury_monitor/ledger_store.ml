(* ledger_store.ml -- finds the staking ledgers that the proposals need. A
   verified ledger is kept in memory: hashing one takes about a minute. An
   error is not, so that a file added later is found. *)

open Core
open Async
open Mina_base

type t =
  { depth : int; dir : string; verified : Staking_ledger.t Ledger_hash.Table.t }

let create ~depth ~dir = { depth; dir; verified = Ledger_hash.Table.create () }

let filename t hash = t.dir ^/ Ledger_hash.to_base58_check hash ^ ".json"

let load t ~file hash =
  let ledger = Staking_ledger.load ~depth:t.depth ~file hash in
  Result.iter ledger ~f:(fun data -> Hashtbl.set t.verified ~key:hash ~data) ;
  ledger

let find t hash =
  let file = filename t hash in
  match Hashtbl.find t.verified hash with
  | Some ledger ->
      return (Ok ledger)
  | None -> (
      match%map Sys.file_exists_exn file with
      | true ->
          load t ~file hash
      | false ->
          Or_error.errorf "there is no staking ledger %s" file )

(* The lookup that an audit needs for the ledgers with the given hashes. *)
let find_all t hashes =
  let%map ledgers =
    Deferred.List.map hashes ~how:`Sequential ~f:(fun hash ->
        let%map ledger = find t hash in
        (hash, ledger) )
  in
  let ledgers = Ledger_hash.Table.of_alist_exn ledgers in
  fun hash ->
    match Hashtbl.find ledgers hash with
    | Some ledger ->
        ledger
    | None ->
        Or_error.errorf "the staking ledger %s was not loaded"
          (Ledger_hash.to_base58_check hash)
