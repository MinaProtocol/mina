open Core_kernel
open Mina_base
open Snark_params.Tick
open Currency

module Poly : sig
  [%%versioned:
  module Stable : sig
    module V3 : sig
      type ( 'staged_ledger_hash
           , 'snarked_ledger_hash
           , 'local_state
           , 'time
           , 'body_reference
           , 'signed_amount
           , 'pending_coinbase_stack
           , 'fee_excess
           , 'sok_digest
           , 'pending_coinbase_stack_index
           , 'length )
           t =
            ( 'staged_ledger_hash
            , 'snarked_ledger_hash
            , 'local_state
            , 'time
            , 'body_reference
            , 'signed_amount
            , 'pending_coinbase_stack
            , 'fee_excess
            , 'sok_digest
            , 'pending_coinbase_stack_index
            , 'length )
            Mina_wire_types.Mina_state.Blockchain_state.Poly.V3.t =
        { staged_ledger_hash : 'staged_ledger_hash
        ; staged_total_supply : 'signed_amount
        ; pending_coinbase_stack_index : 'pending_coinbase_stack_index
        ; genesis_ledger_hash : 'snarked_ledger_hash
        ; ledger_proof_statement :
            ( 'snarked_ledger_hash
            , 'signed_amount
            , 'pending_coinbase_stack
            , 'fee_excess
            , 'sok_digest
            , 'local_state
            , 'length )
            Snarked_ledger_state.Poly.Stable.V3.t
        ; timestamp : 'time
        ; body_reference : 'body_reference
        }
      [@@deriving sexp, fields, equal, compare, hash, yojson, hlist]
    end

    module V2 : sig
      type ( 'staged_ledger_hash
           , 'snarked_ledger_hash
           , 'local_state
           , 'time
           , 'body_reference
           , 'signed_amount
           , 'pending_coinbase_stack
           , 'fee_excess
           , 'sok_digest )
           t =
            ( 'staged_ledger_hash
            , 'snarked_ledger_hash
            , 'local_state
            , 'time
            , 'body_reference
            , 'signed_amount
            , 'pending_coinbase_stack
            , 'fee_excess
            , 'sok_digest )
            Mina_wire_types.Mina_state.Blockchain_state.Poly.V2.t =
        { staged_ledger_hash : 'staged_ledger_hash
        ; genesis_ledger_hash : 'snarked_ledger_hash
        ; ledger_proof_statement :
            ( 'snarked_ledger_hash
            , 'signed_amount
            , 'pending_coinbase_stack
            , 'fee_excess
            , 'sok_digest
            , 'local_state )
            Snarked_ledger_state.Poly.Stable.V2.t
        ; timestamp : 'time
        ; body_reference : 'body_reference
        }
      [@@deriving sexp, fields, equal, compare, hash, yojson, hlist]
    end
  end]
end

module Value : sig
  [%%versioned:
  module Stable : sig
    module V3 : sig
      type t =
        ( Staged_ledger_hash.Stable.V2.t
        , Frozen_ledger_hash.Stable.V1.t
        , Local_state.Stable.V1.t
        , Block_time.Stable.V1.t
        , Consensus.Body_reference.Stable.V1.t
        , Amount.Stable.V1.t
        , Pending_coinbase.Stack_versioned.Stable.V1.t
        , Fee_excess.Stable.V2.t
        , unit
        , Mina_numbers.Index.Stable.V1.t
        , Mina_numbers.Length.Stable.V1.t )
        Poly.Stable.V3.t
      [@@deriving sexp, equal, compare, hash, yojson]

      val to_latest : t -> t
    end

    module V2 : sig
      type t =
        ( Staged_ledger_hash.Stable.V1.t
        , Frozen_ledger_hash.Stable.V1.t
        , Local_state.Stable.V1.t
        , Block_time.Stable.V1.t
        , Consensus.Body_reference.Stable.V1.t
        , (Amount.Stable.V1.t, Sgn.Stable.V1.t) Signed_poly.Stable.V1.t
        , Pending_coinbase.Stack_versioned.Stable.V1.t
        , Fee_excess.Stable.V1.t
        , unit )
        Poly.Stable.V2.t
      [@@deriving sexp, equal, compare, hash, yojson]

      val to_latest : t -> V3.t

      val to_input : t -> Field.t Random_oracle.Input.Chunked.t
    end
  end]
end

include
  Snarkable.S
    with type var =
      ( Staged_ledger_hash.var
      , Frozen_ledger_hash.var
      , Local_state.Checked.t
      , Block_time.Checked.t
      , Consensus.Body_reference.var
      , Currency.Amount.var
      , Pending_coinbase.Stack.var
      , Fee_excess.var
      , unit
      , Mina_numbers.Index.Checked.t
      , Mina_numbers.Length.Checked.t )
      Poly.t
     and type value := Value.t

val staged_ledger_hash :
     ('staged_ledger_hash, _, _, _, _, _, _, _, _, _, _) Poly.t
  -> 'staged_ledger_hash

val staged_total_supply :
  (_, _, _, _, _, 'signed_amount, _, _, _, _, _) Poly.t -> 'signed_amount

(** The pending coinbase ring slot of the stack for the newest scan state
    tree *)
val pending_coinbase_stack_index :
  (_, _, _, _, _, _, _, _, _, 'index, _) Poly.t -> 'index

val snarked_ledger_hash :
     (_, 'snarked_ledger_hash, _, _, _, _, _, _, _, _, _) Poly.t
  -> 'snarked_ledger_hash

val snarked_local_state :
  (_, _, 'local_state, _, _, _, _, _, _, _, _) Poly.t -> 'local_state

(** The staged ledger's merkle root. *)
val staged_ledger_ledger_hash : Value.t -> Ledger_hash.t

val blockchain_snarked_up_to_height : Value.t -> Mina_numbers.Length.t

val genesis_ledger_hash :
     (_, 'snarked_ledger_hash, _, _, _, _, _, _, _, _, _) Poly.t
  -> 'snarked_ledger_hash

val ledger_proof_statement :
     ( _
     , 'snarked_ledger_hash
     , 'local_state
     , _
     , _
     , 'signed_amount
     , 'pending_coinbase_stack
     , 'fee_excess
     , 'sok_digest
     , _
     , 'length )
     Poly.t
  -> ( 'snarked_ledger_hash
     , 'signed_amount
     , 'pending_coinbase_stack
     , 'fee_excess
     , 'sok_digest
     , 'local_state
     , 'length )
     Snarked_ledger_state.Poly.t

val timestamp : (_, _, _, 'time, _, _, _, _, _, _, _) Poly.t -> 'time

val body_reference : (_, _, _, _, 'ref, _, _, _, _, _, _) Poly.t -> 'ref

val create_value :
     staged_ledger_hash:Staged_ledger_hash.t
  -> staged_total_supply:Currency.Amount.t
  -> pending_coinbase_stack_index:Mina_numbers.Index.t
  -> genesis_ledger_hash:Frozen_ledger_hash.t
  -> timestamp:Block_time.t
  -> body_reference:Consensus.Body_reference.t
  -> ledger_proof_statement:Snarked_ledger_state.t
  -> Value.t

val negative_one :
     constraint_constants:Genesis_constants.Constraint_constants.t
  -> consensus_constants:Consensus.Constants.t
  -> fork:Genesis_constants.Fork_constants.t option
  -> genesis_ledger_hash:Ledger_hash.t
  -> genesis_total_currency:Currency.Amount.t
  -> genesis_body_reference:Consensus.Body_reference.t
  -> Value.t

val genesis :
     constraint_constants:Genesis_constants.Constraint_constants.t
  -> consensus_constants:Consensus.Constants.t
  -> fork:Genesis_constants.Fork_constants.t option
  -> genesis_ledger_hash:Ledger_hash.t
  -> genesis_total_currency:Currency.Amount.t
  -> genesis_body_reference:Consensus.Body_reference.t
  -> Value.t

val set_timestamp :
     ( 'staged_ledger_hash
     , 'lh
     , 'ls
     , 'time
     , 'body_ref
     , 'signed_amount
     , 'pending_coinbase_stack
     , 'fee_excess
     , 'sok_digest
     , 'pending_coinbase_stack_index
     , 'length )
     Poly.t
  -> 'time
  -> ( 'staged_ledger_hash
     , 'lh
     , 'ls
     , 'time
     , 'body_ref
     , 'signed_amount
     , 'pending_coinbase_stack
     , 'fee_excess
     , 'sok_digest
     , 'pending_coinbase_stack_index
     , 'length )
     Poly.t

val to_input : Value.t -> Field.t Random_oracle.Input.Chunked.t

val var_to_input : var -> Field.Var.t Random_oracle.Input.Chunked.t Checked.t

type display =
  ( string
  , string
  , Local_state.display
  , string
  , string
  , string
  , string
  , string
  , unit
  , string
  , string )
  Poly.t
[@@deriving yojson]

val display : Value.t -> display
