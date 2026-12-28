(** Ledger hashes after the first pass of transaction application.

    The first pass of a transaction can produce a ledger that later becomes a
    snarked ledger. The replayer keeps these hashes, each with its order of
    occurrence, to find the transaction that produced a given snarked ledger
    hash. A value of type [t] holds the hashes and the last snarked ledger
    hash that was found. *)

type t

(** A new value. The set of hashes is empty. The last snarked ledger hash is
    [Mina_base.Ledger_hash.empty_hash]. *)
val create : unit -> t

(** Add a hash. Its order of occurrence is the number of earlier calls to
    [add] on the same [t]. *)
val add : t -> Mina_base.Ledger_hash.t -> unit

(** Find an element of the set that has the given hash. If several elements
    have this hash, the result can be any of them. The result has the hash and
    the order of occurrence. *)
val find :
  t -> Mina_base.Ledger_hash.t -> (Mina_base.Ledger_hash.t * int) option

(** Remove all elements whose order of occurrence is less than the given
    number. *)
val flush_older_than : t -> int -> unit

(** All hashes in the set, in order of occurrence. *)
val to_sorted_list : t -> Mina_base.Ledger_hash.t list

val get_last_snarked_hash : t -> Mina_base.Ledger_hash.t

val set_last_snarked_hash : t -> Mina_base.Ledger_hash.t -> unit
