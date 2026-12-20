open Core_kernel

exception Format_mismatch of { expected : string option; found : string option }

module Sexp (Inputs : Intf.LOOKUP_KEY_IDS) = struct
  open Inputs

  let format = None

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

module Binary (Inputs : Intf.LOOKUP_KEY_IDS) = struct
  open Inputs

  module Tag = struct
    let account_location = '\x01'

    let token_owner = '\x02'

    let tokens = '\x03'
  end

  let format = Some "binary"

  let tagged tag ~size ~write =
    let buf = Bigstring.create (1 + size) in
    Bigstring.set buf 0 tag ;
    let end_pos = write buf ~pos:1 in
    assert (end_pos = Bigstring.length buf) ;
    buf

  let account_location account_id =
    let pk = Account_id.public_key account_id in
    let token_id = Account_id.token_id account_id in
    tagged Tag.account_location
      ~size:
        ( Key.Stable.V1.bin_size_t pk
        + Token_id.Stable.Latest.bin_size_t token_id )
      ~write:(fun buf ~pos ->
        let pos = Key.Stable.V1.bin_write_t buf ~pos pk in
        Token_id.Stable.Latest.bin_write_t buf ~pos token_id )

  let token_owner token_id =
    tagged Tag.token_owner ~size:(Token_id.Stable.Latest.bin_size_t token_id)
      ~write:(fun buf ~pos ->
        Token_id.Stable.Latest.bin_write_t buf ~pos token_id )

  let tokens pk =
    tagged Tag.tokens ~size:(Key.Stable.V1.bin_size_t pk)
      ~write:(fun buf ~pos -> Key.Stable.V1.bin_write_t buf ~pos pk)
end

module Public_key_hash (Inputs : sig
  module Key : T

  module Token_id : Intf.Token_id

  module Account_id : T

  module Hashed_account_id :
    Intf.Hashed_account_id
      with type key := Key.t
       and type token_id := Token_id.t
       and type account_id := Account_id.t
end) =
struct
  open Inputs

  include Binary (struct
    module Key = Hashed_account_id.Public_key_hash
    module Token_id = Token_id

    module Account_id = struct
      include Hashed_account_id

      let public_key = public_key_hash
    end
  end)

  let format = Some "public_key_hash"
end
