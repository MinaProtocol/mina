open Core_kernel

module Sexp (Inputs : sig
  module Key : Intf.Key

  module Token_id : Intf.Token_id

  module Account_id :
    Intf.Account_id with type key := Key.t and type token_id := Token_id.t
end) =
struct
  open Inputs

  let account_location account_id =
    Bigstring.of_string
      ( "$"
      ^ Format.sprintf
          !"%{sexp: Key.t}!%{sexp: Token_id.t}"
          (Account_id.public_key account_id)
          (Account_id.token_id account_id) )

  let token_owner token_id =
    Bigstring.of_string (Format.sprintf !"$tid!%{sexp: Token_id.t}" token_id)

  let tokens pk =
    Bigstring.of_string (Format.sprintf !"$tids!%{sexp: Key.t}" pk)
end
