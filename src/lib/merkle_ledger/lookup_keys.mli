open Core_kernel

(** Raised when a database is opened with lookup keys in a different format
    from those it holds. A [found] of [None] is a database holding {!Sexp}
    keys, which records no format. *)
exception Format_mismatch of { expected : string option; found : string option }

(** Lookup keys that write each id as its sexp. *)
module Sexp (Inputs : Intf.LOOKUP_KEY_IDS) :
  Intf.LOOKUP_KEYS
    with type key := Inputs.Key.t
     and type token_id := Inputs.Token_id.t
     and type account_id := Inputs.Account_id.t

(** Lookup keys that write each id with bin_prot, after a byte identifying the
    index. Those bytes are distinct from the first byte of every {!Sexp} key,
    so the keys of the two never coincide. *)
module Binary (Inputs : Intf.LOOKUP_KEY_IDS) :
  Intf.LOOKUP_KEYS
    with type key := Inputs.Key.t
     and type token_id := Inputs.Token_id.t
     and type account_id := Inputs.Account_id.t

(** {!Binary} keys, with the hash of a public key in place of the key. *)
module Public_key_hash (Inputs : sig
  module Key : T

  module Token_id : Intf.Token_id

  module Account_id : T

  module Hashed_account_id :
    Intf.Hashed_account_id
      with type key := Key.t
       and type token_id := Token_id.t
       and type account_id := Account_id.t
end) :
  Intf.LOOKUP_KEYS
    with type key := Inputs.Hashed_account_id.Public_key_hash.t
     and type token_id := Inputs.Token_id.t
     and type account_id := Inputs.Hashed_account_id.t
