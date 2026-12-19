(** An {!Account_id} with the public key replaced by its hash. *)

open Core_kernel
module Public_key_hash = Public_key_hash

[%%versioned
module Stable = struct
  module V1 = struct
    type t =
      { public_key_hash : Public_key_hash.Stable.V1.t
      ; token_id : Token_id.Stable.V2.t
      }
    [@@deriving sexp, yojson, equal, compare, hash, fields]

    let to_latest = Fn.id
  end
end]

[%%define_locally Stable.Latest.(public_key_hash, token_id)]

let of_account_id account_id =
  { public_key_hash =
      Public_key_hash.of_public_key (Account_id.public_key account_id)
  ; token_id = Account_id.token_id account_id
  }

include Comparable.Make_binable (Stable.Latest)
include Hashable.Make_binable (Stable.Latest)
