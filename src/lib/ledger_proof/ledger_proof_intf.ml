open Core_kernel
open Mina_base

module type S = sig
  type t [@@deriving compare, equal, sexp, yojson, hash]

  [%%versioned:
  module Stable : sig
    [@@@no_toplevel_latest_type]

    module V3 : sig
      type nonrec t = t [@@deriving compare, equal, sexp, yojson, hash]

      val to_latest : t -> t
    end

    module V2 : sig
      type t [@@deriving compare, equal, sexp, yojson, hash]

      val to_latest : t -> V3.t
    end
  end]

  val create :
       statement:Mina_state.Snarked_ledger_state.t
    -> sok_digest:Sok_message.Digest.t
    -> proof:Proof.t
    -> t

  val statement_target :
       Mina_state.Snarked_ledger_state.t
    -> ( Frozen_ledger_hash.t
       , Pending_coinbase.Stack_versioned.t
       , Mina_state.Local_state.t
       , Mina_base.Fee_excess.t
       , Currency.Amount.t
       , Mina_numbers.Length.t )
       Mina_state.Registers.t

  val statement : t -> Mina_state.Snarked_ledger_state.t

  val statement_with_sok : t -> Mina_state.Snarked_ledger_state.With_sok.t

  val sok_digest : t -> Sok_message.Digest.t

  val statement_with_sok_target :
       Mina_state.Snarked_ledger_state.With_sok.t
    -> ( Frozen_ledger_hash.t
       , Pending_coinbase.Stack_versioned.t
       , Mina_state.Local_state.t
       , Mina_base.Fee_excess.t
       , Currency.Amount.t
       , Mina_numbers.Length.t )
       Mina_state.Registers.t

  val underlying_proof : t -> Proof.t

  val snarked_ledger_hash : t -> Frozen_ledger_hash.t

  module Cached : sig
    type t =
      ( Mina_state.Snarked_ledger_state.With_sok.t
      , Proof_cache_tag.t )
      Proof_carrying_data.t

    val write_proof_to_disk :
      proof_cache_db:Proof_cache_tag.cache_db -> Stable.Latest.t -> t

    val read_proof_from_disk : t -> Stable.Latest.t

    (** Writes the same bytes as serializing [read_proof_from_disk t] as
        [Stable.Latest.t], but copies the proof's stored serialization instead
        of decoding and re-encoding it. *)
    val bin_writer_stable : t Bin_prot.Type_class.writer

    val statement : t -> Mina_state.Snarked_ledger_state.t

    val underlying_proof : t -> Proof_cache_tag.t

    val create :
         statement:Mina_state.Snarked_ledger_state.t
      -> sok_digest:Sok_message.Digest.t
      -> proof:Proof_cache_tag.t
      -> t
  end
end
