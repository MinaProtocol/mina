(** A public key together with its hash. Build one with [of_public_key], so
    that the two always agree. *)

open Core_kernel
open Mina_base_import

[%%versioned
module Stable = struct
  module V1 = struct
    type t =
      { curve_point : Public_key.Compressed.Stable.V1.t
      ; hash : Public_key_hash.Stable.V1.t
      }
    [@@deriving equal, compare, hash, hlist]

    let to_latest = Fn.id

    let of_public_key curve_point =
      { curve_point; hash = Public_key_hash.of_public_key curve_point }

    (* The hash is left out of the text formats, and recomputed on reading. *)

    let sexp_of_t { curve_point; _ } =
      Public_key.Compressed.sexp_of_t curve_point

    let t_of_sexp sexp = of_public_key (Public_key.Compressed.t_of_sexp sexp)

    let to_yojson { curve_point; _ } =
      Public_key.Compressed.to_yojson curve_point

    let of_yojson json =
      Result.map ~f:of_public_key (Public_key.Compressed.of_yojson json)
  end
end]

[%%define_locally
Stable.Latest.(of_public_key, sexp_of_t, t_of_sexp, to_yojson, of_yojson)]

let empty = of_public_key Public_key.Compressed.empty

let to_input { curve_point; hash } =
  Random_oracle.Input.Chunked.(
    append (Public_key.Compressed.to_input curve_point) (field hash))

module Checked = struct
  open Snark_params.Tick

  type t =
    { curve_point : Public_key.Compressed.var; hash : Public_key_hash.var }
  [@@deriving hlist]

  let of_public_key curve_point =
    let%map hash = Public_key_hash.Checked.of_public_key curve_point in
    { curve_point; hash }

  let to_input { curve_point; hash } =
    Random_oracle.Input.Chunked.(
      append (Public_key.Compressed.Checked.to_input curve_point) (field hash))

  let if_ cond ~then_ ~else_ =
    let%map curve_point =
      Public_key.Compressed.Checked.if_ cond ~then_:then_.curve_point
        ~else_:else_.curve_point
    and hash = Field.Checked.if_ cond ~then_:then_.hash ~else_:else_.hash in
    { curve_point; hash }
end

type var = Checked.t

let typ : (var, t) Snark_params.Tick.Typ.t =
  Snark_params.Tick.Typ.of_hlistable
    [ Public_key.Compressed.typ; Public_key_hash.typ ]
    ~var_to_hlist:Checked.to_hlist ~var_of_hlist:Checked.of_hlist
    ~value_to_hlist:Stable.Latest.to_hlist
    ~value_of_hlist:Stable.Latest.of_hlist

let var_of_t ({ curve_point; hash } : t) : var =
  { curve_point = Public_key.Compressed.var_of_t curve_point
  ; hash = Public_key_hash.var_of_t hash
  }
