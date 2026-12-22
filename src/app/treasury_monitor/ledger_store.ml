(* ledger_store.ml -- finds the staking ledgers that the proposals need. A
   verified ledger is kept in memory: hashing one takes about a minute. An
   error is not, so that a file added later is found. *)

open Core
open Async
open Mina_base

type t =
  { depth : int
  ; dir : string
  ; fetch : bool
  ; verified : Staking_ledger.t Ledger_hash.Table.t
  ; rejected : String.Hash_set.t
  }

let create ~depth ~dir ~fetch =
  { depth
  ; dir
  ; fetch
  ; verified = Ledger_hash.Table.create ()
  ; rejected = String.Hash_set.create ()
  }

let filename t hash = t.dir ^/ Ledger_hash.to_base58_check hash ^ ".json"

let load t ~file hash =
  let ledger = Staking_ledger.load ~depth:t.depth ~file hash in
  Result.iter ledger ~f:(fun data -> Hashtbl.set t.verified ~key:hash ~data) ;
  ledger

(* The file gets its name only once its root is verified. An export with a wrong
   root is not downloaded again. *)
let fetch t hash =
  let open Deferred.Or_error.Let_syntax in
  let file = filename t hash in
  let partial = file ^ ".part" in
  let%bind name = Ledger_bucket.find ~skip:(Hash_set.mem t.rejected) hash in
  let%bind () = Ledger_bucket.download ~file:partial name in
  match load t ~file:partial hash with
  | Ok ledger ->
      let%map () =
        Deferred.Or_error.try_with ~here:[%here] (fun () ->
            Unix.rename ~src:partial ~dst:file )
      in
      ledger
  | Error error ->
      Hash_set.add t.rejected name ;
      Deferred.return (Error error)

let find t hash =
  let file = filename t hash in
  match Hashtbl.find t.verified hash with
  | Some ledger ->
      return (Ok ledger)
  | None -> (
      match%bind Sys.file_exists_exn file with
      | true ->
          return (load t ~file hash)
      | false when t.fetch ->
          fetch t hash
          >>| Or_error.tag
                ~tag:(sprintf "cannot fetch the staking ledger %s" file)
      | false ->
          return (Or_error.errorf "there is no staking ledger %s" file) )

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
