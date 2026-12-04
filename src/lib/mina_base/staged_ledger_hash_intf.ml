module type Full = sig
  open Core_kernel
  open Snark_params.Tick

  type t [@@deriving sexp, equal, compare, hash, yojson]

  include Hashable with type t := t

  type value [@@deriving sexp, equal, compare, hash]

  type var

  val var_of_t : t -> var

  val typ : (var, t) Typ.t

  val var_to_input : var -> Field.Var.t Random_oracle.Input.Chunked.t

  val to_input : t -> Field.t Random_oracle.Input.Chunked.t

  val genesis :
       constraint_constants:Genesis_constants.Constraint_constants.t
    -> genesis_ledger_hash:Ledger_hash.t
    -> t

  module Stable : sig
    module V2 : sig
      type nonrec t = t
      [@@deriving bin_io, sexp, equal, compare, hash, yojson, version]
    end

    module V1 : sig
      type t [@@deriving bin_io, sexp, equal, compare, hash, yojson, version]

      val to_latest : t -> V2.t

      val to_input : t -> Field.t Random_oracle.Input.Chunked.t
    end

    module Latest : module type of V2
  end

  module Aux_hash : sig
    type t

    module Stable : sig
      module V1 : sig
        type nonrec t = t
        [@@deriving bin_io, sexp, equal, compare, hash, yojson, version]
      end

      module Latest : module type of V1
    end

    val of_bytes : string -> t

    val to_bytes : t -> string

    val to_base58_check : t -> string

    val of_base58_check_exn : string -> t

    val compare : t -> t -> int

    val sexp_of_t : t -> Ppx_sexp_conv_lib.Sexp.t

    val dummy : t

    val of_sha256 : Digestif.SHA256.t -> t

    val gen : t Quickcheck.Generator.t
  end

  module Pending_coinbase_aux : sig
    type t

    module Stable : sig
      module V1 : sig
        type nonrec t = t
        [@@deriving bin_io, sexp, equal, compare, hash, yojson, version]
      end

      module Latest : module type of V1
    end

    val to_base58_check : t -> string

    val of_base58_check_exn : string -> t

    val dummy : t
  end

  module Non_snark : sig
    type t [@@deriving sexp, equal, compare, hash, yojson]

    module Stable : sig
      module V2 : sig
        type nonrec t = t
        [@@deriving bin_io, sexp, equal, compare, hash, yojson, version]
      end

      module V1 : sig
        type t [@@deriving bin_io, sexp, equal, compare, hash, yojson, version]

        val to_latest : t -> V2.t
      end

      module Latest : module type of V2
    end

    type var

    val typ : (var, t) Typ.t
  end

  val non_snark : t -> Non_snark.t

  val ledger_hash : t -> Ledger_hash.t

  val ledger_hash_var : var -> Ledger_hash.var

  (** Replace the ledger hash, keeping the other components. *)
  val with_ledger_hash : t -> Ledger_hash.t -> t

  val aux_hash : t -> Aux_hash.t

  val pending_coinbase_aux : t -> Pending_coinbase_aux.t

  val pending_coinbase_hash : t -> Pending_coinbase.Hash.t

  val pending_coinbase_hash_var : var -> Pending_coinbase.Hash.var

  val create_var :
       non_snark:Non_snark.var
    -> ledger_hash:Ledger_hash.var
    -> pending_coinbase_hash:Pending_coinbase.Hash.var
    -> var

  val of_aux_ledger_and_coinbase_hash :
    Aux_hash.t -> Ledger_hash.t -> Pending_coinbase.t -> t
end
