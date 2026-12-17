(** A public key together with its hash. Build one with [of_public_key], so
    that the two always agree. *)

open Core_kernel
open Mina_base_import

module Poly = struct
  [%%versioned
  module Stable = struct
    module V1 = struct
      type ('curve_point, 'hash) t =
        { curve_point : 'curve_point; hash : 'hash }
      [@@deriving equal, compare, hash, hlist]
    end
  end]
end

let of_public_key curve_point =
  { Poly.curve_point; hash = Public_key_hash.of_public_key curve_point }

[%%versioned
module Stable = struct
  module V1 = struct
    type t =
      ( Public_key.Compressed.Stable.V1.t
      , Public_key_hash.Stable.V1.t )
      Poly.Stable.V1.t
    [@@deriving equal, compare, hash]

    let to_latest = Fn.id

    (* The hash is left out of the text formats, and recomputed on reading. *)

    let sexp_of_t ({ curve_point; _ } : t) =
      Public_key.Compressed.sexp_of_t curve_point

    let t_of_sexp sexp = of_public_key (Public_key.Compressed.t_of_sexp sexp)

    let to_yojson ({ curve_point; _ } : t) =
      Public_key.Compressed.to_yojson curve_point

    let of_yojson json =
      Result.map ~f:of_public_key (Public_key.Compressed.of_yojson json)
  end
end]

[%%define_locally Stable.Latest.(sexp_of_t, t_of_sexp, to_yojson, of_yojson)]

let empty = of_public_key Public_key.Compressed.empty

let to_input ({ curve_point; hash } : t) =
  Random_oracle.Input.Chunked.(
    append (Public_key.Compressed.to_input curve_point) (field hash))

type var = (Public_key.Compressed.var, Public_key_hash.var) Poly.t

let typ : (var, t) Snark_params.Tick.Typ.t =
  Snark_params.Tick.Typ.of_hlistable
    [ Public_key.Compressed.typ; Public_key_hash.typ ]
    ~var_to_hlist:Poly.to_hlist ~var_of_hlist:Poly.of_hlist
    ~value_to_hlist:Poly.to_hlist ~value_of_hlist:Poly.of_hlist

let var_of_t ({ curve_point; hash } : t) : var =
  { curve_point = Public_key.Compressed.var_of_t curve_point
  ; hash = Public_key_hash.var_of_t hash
  }

module Checked = struct
  open Snark_params.Tick

  let of_public_key curve_point : var Checked.t =
    let%map hash = Public_key_hash.Checked.of_public_key curve_point in
    { Poly.curve_point; hash }

  let to_input ({ curve_point; hash } : var) =
    Random_oracle.Input.Chunked.(
      append (Public_key.Compressed.Checked.to_input curve_point) (field hash))

  let if_ cond ~(then_ : var) ~(else_ : var) : var Checked.t =
    let%map curve_point =
      Public_key.Compressed.Checked.if_ cond ~then_:then_.curve_point
        ~else_:else_.curve_point
    and hash = Field.Checked.if_ cond ~then_:then_.hash ~else_:else_.hash in
    { Poly.curve_point; hash }
end
