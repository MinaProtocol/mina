open Core_kernel
open Mina_base

module Poly : sig
  type ('blockchain_state, 'consensus_transition, 'pending_coinbase_update) t =
    { blockchain_state : 'blockchain_state
    ; consensus_transition : 'consensus_transition
    ; pending_coinbase_update : 'pending_coinbase_update
    }
  [@@deriving sexp, fields]

  module Stable : sig
    module V1 : sig
      type ( 'blockchain_state
           , 'consensus_transition
           , 'pending_coinbase_update )
           t
      [@@deriving bin_io, sexp, version]
    end

    module Latest : module type of V1
  end
  with type ( 'blockchain_state
            , 'consensus_transition
            , 'pending_coinbase_update )
            V1.t =
    ('blockchain_state, 'consensus_transition, 'pending_coinbase_update) t
end

module Blockchain_state_inputs : sig
  module Poly : sig
    type ( 'non_snark_staged_ledger_hash
         , 'ledger_hash
         , 'amount
         , 'pending_coinbase_stack_index
         , 'time
         , 'body_reference )
         t =
      { non_snark_staged_ledger_hash : 'non_snark_staged_ledger_hash
      ; staged_ledger_ledger_hash : 'ledger_hash
      ; staged_total_supply : 'amount
      ; pending_coinbase_stack_index : 'pending_coinbase_stack_index
      ; timestamp : 'time
      ; body_reference : 'body_reference
      }
    [@@deriving sexp, to_yojson]

    module Stable : sig
      module V1 : sig
        type ( 'non_snark_staged_ledger_hash
             , 'ledger_hash
             , 'amount
             , 'pending_coinbase_stack_index
             , 'time
             , 'body_reference )
             t
        [@@deriving bin_io, sexp, to_yojson, version]
      end

      module Latest : module type of V1
    end
    with type ( 'non_snark_staged_ledger_hash
              , 'ledger_hash
              , 'amount
              , 'pending_coinbase_stack_index
              , 'time
              , 'body_reference )
              V1.t =
      ( 'non_snark_staged_ledger_hash
      , 'ledger_hash
      , 'amount
      , 'pending_coinbase_stack_index
      , 'time
      , 'body_reference )
      t
  end

  module Value : sig
    [%%versioned:
    module Stable : sig
      module V1 : sig
        type t =
          ( Staged_ledger_hash.Non_snark.Stable.V2.t
          , Ledger_hash.Stable.V1.t
          , Currency.Amount.Stable.V1.t
          , Mina_numbers.Index.Stable.V1.t
          , Block_time.Stable.V1.t
          , Consensus.Body_reference.Stable.V1.t )
          Poly.Stable.V1.t
        [@@deriving sexp, to_yojson]
      end
    end]
  end

  type var =
    ( Staged_ledger_hash.Non_snark.var
    , Ledger_hash.var
    , Currency.Amount.var
    , Mina_numbers.Index.Checked.t
    , Block_time.Checked.t
    , Consensus.Body_reference.var )
    Poly.t

  val typ : (var, Value.t) Snark_params.Tick.Typ.t

  val of_blockchain_state : Blockchain_state.Value.t -> Value.t
end

module Value : sig
  [%%versioned:
  module Stable : sig
    module V3 : sig
      type t =
        ( Blockchain_state_inputs.Value.Stable.V1.t
        , Consensus.Data.Consensus_transition.Value.Stable.V1.t
        , Pending_coinbase.Update.Stable.V2.t )
        Poly.Stable.V1.t
      [@@deriving sexp, to_yojson]
    end

    module V2 : sig
      type t =
        ( Blockchain_state.Value.Stable.V2.t
        , Consensus.Data.Consensus_transition.Value.Stable.V1.t
        , Pending_coinbase.Update.Stable.V1.t )
        Poly.Stable.V1.t
      [@@deriving sexp, to_yojson]

      val to_latest : t -> V3.t
    end
  end]
end

type value = Value.t

type blockchain_state_var = Blockchain_state_inputs.var

type var =
  ( blockchain_state_var
  , Consensus.Data.Consensus_transition.var
  , Pending_coinbase.Update.var )
  Poly.t

include
  Snark_params.Tick.Snarkable.S with type value := Value.t and type var := var

val create_value :
     blockchain_state:Blockchain_state.Value.t
  -> consensus_transition:Consensus.Data.Consensus_transition.Value.Stable.V1.t
  -> pending_coinbase_update:Pending_coinbase.Update.t
  -> unit
  -> Value.t

val genesis :
     constraint_constants:Genesis_constants.Constraint_constants.t
  -> consensus_constants:Consensus.Constants.t
  -> genesis_ledger:Mina_ledger.Ledger.t Lazy.t
  -> genesis_body_reference:Consensus.Body_reference.t
  -> Value.t

val consensus_transition :
  (_, 'consensus_transition, _) Poly.t -> 'consensus_transition

val pending_coinbase_update :
  (_, _, 'pending_coinbase_action) Poly.t -> 'pending_coinbase_action

val blockchain_state : ('blockchain_state, _, _) Poly.t -> 'blockchain_state
