(** Raised when a database is opened with lookup keys in a different format
    from those it holds. A [found] of [None] is a database holding {!Sexp}
    keys, which records no format. *)
exception Format_mismatch of { expected : string option; found : string option }

(** Lookup keys that write each id as its sexp. *)
module Sexp (Inputs : sig
  module Key : Intf.Key

  module Token_id : Intf.Token_id

  module Account_id :
    Intf.Account_id with type key := Key.t and type token_id := Token_id.t
end) :
  Intf.LOOKUP_KEYS
    with type key := Inputs.Key.t
     and type token_id := Inputs.Token_id.t
     and type account_id := Inputs.Account_id.t

(** Lookup keys that write each id with bin_prot, after a byte identifying the
    index. Those bytes are distinct from the first byte of every {!Sexp} key,
    so the keys of the two never coincide. *)
module Binary (Inputs : sig
  module Key : Intf.Key

  module Token_id : Intf.Token_id

  module Account_id :
    Intf.Account_id with type key := Key.t and type token_id := Token_id.t
end) :
  Intf.LOOKUP_KEYS
    with type key := Inputs.Key.t
     and type token_id := Inputs.Token_id.t
     and type account_id := Inputs.Account_id.t
