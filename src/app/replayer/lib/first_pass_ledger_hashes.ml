open Core_kernel
open Mina_base

(* ledger hashes after 1st pass, indexed by order of occurrence *)

module Elt = struct
  module T = struct
    type t = Ledger_hash.Stable.Latest.t * int
    [@@deriving bin_io_unversioned, compare, sexp, hash]
  end

  include T
  include Hashable.Make_binable (T)
end

type t =
  { hash_set : Elt.Hash_set.t
  ; mutable count : int
  ; mutable last_snarked_hash : Ledger_hash.t
  }

let create () =
  { hash_set = Elt.Hash_set.create ()
  ; count = 0
  ; last_snarked_hash = Ledger_hash.empty_hash
  }

let add t ledger_hash =
  Base.Hash_set.add t.hash_set (ledger_hash, t.count) ;
  t.count <- t.count + 1

let find t ledger_hash =
  Base.Hash_set.find t.hash_set ~f:(fun (hash, _n) ->
      Ledger_hash.equal hash ledger_hash )

(* once we find a snarked ledger hash corresponding to a ledger hash, don't need to store earlier ones *)
let flush_older_than t ndx =
  let elts = Base.Hash_set.to_list t.hash_set in
  List.iter elts ~f:(fun ((_hash, n) as elt) ->
      if n < ndx then Base.Hash_set.remove t.hash_set elt )

let to_sorted_list t =
  let elts = Base.Hash_set.to_list t.hash_set in
  List.sort elts ~compare:(fun (_h1, n1) (_h2, n2) -> Int.compare n1 n2)
  |> List.map ~f:(fun (h, _n) -> h)

let get_last_snarked_hash t = t.last_snarked_hash

let set_last_snarked_hash t hash = t.last_snarked_hash <- hash
