open Core_kernel

module Base58_check = Base58_check.Make (struct
  let description = "Public key hash"

  let version_byte = Base58_check.Version_bytes.public_key_hash
end)

let to_base58_check t =
  Base58_check.encode
    (Binable.to_string (module Pickles.Backend.Tick.Field.Stable.Latest) t)

let of_base58_check_exn s =
  Binable.of_string
    (module Pickles.Backend.Tick.Field.Stable.Latest)
    (Base58_check.decode_exn s)

let of_base58_check s = Or_error.try_with (fun () -> of_base58_check_exn s)

[%%versioned
module Stable = struct
  module V1 = struct
    type t = Pickles.Backend.Tick.Field.Stable.V1.t
    [@@deriving sexp, equal, compare, hash]

    let to_yojson t : Yojson.Safe.t = `String (to_base58_check t)

    let of_yojson : Yojson.Safe.t -> (t, string) Result.t = function
      | `String s ->
          Result.map_error (of_base58_check s) ~f:Error.to_string_hum
      | _ ->
          Error "Public_key_hash.of_yojson: expected a string"

    let to_latest = Fn.id
  end
end]

[%%define_locally Stable.Latest.(to_yojson, of_yojson)]

include Comparable.Make_binable (Stable.Latest)
include Hashable.Make_binable (Stable.Latest)

let gen : t Quickcheck.Generator.t = Snark_params.Tick.Field.gen

let of_public_key (pk : Signature_lib.Public_key.Compressed.t) : t =
  Random_oracle.hash ~init:Hash_prefix.public_key_hash
    (Random_oracle.pack_input (Signature_lib.Public_key.Compressed.to_input pk))

type var = Snark_params.Tick.Field.Var.t

let typ : (var, t) Snark_params.Tick.Typ.t = Snark_params.Tick.Field.typ

let var_of_t : t -> var = Snark_params.Tick.Field.Var.constant

module Checked = struct
  let of_public_key (pk : Signature_lib.Public_key.Compressed.var) :
      var Snark_params.Tick.Checked.t =
    Snark_params.Tick.make_checked (fun () ->
        Random_oracle.Checked.(
          hash ~init:Hash_prefix.public_key_hash
            (pack_input
               (Signature_lib.Public_key.Compressed.Checked.to_input pk) )) )
end
