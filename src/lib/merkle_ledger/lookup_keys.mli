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
