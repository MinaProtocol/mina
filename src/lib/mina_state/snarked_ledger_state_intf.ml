module type Full = sig
  open Core
  open Mina_base
  open Snark_params
  open Currency

  module Pending_coinbase_stack_state : sig
    module Init_stack : sig
      [%%versioned:
      module Stable : sig
        module V1 : sig
          type t =
            | Base of Pending_coinbase.Stack_versioned.Stable.V1.t
            | Merge
          [@@deriving sexp, hash, compare, equal, yojson]
        end
      end]
    end

    module Poly : sig
      [%%versioned:
      module Stable : sig
        module V1 : sig
          type 'pending_coinbase t =
            { source : 'pending_coinbase; target : 'pending_coinbase }
          [@@deriving compare, equal, fields, hash, sexp, yojson]

          val to_latest :
               ('pending_coinbase -> 'pending_coinbase')
            -> 'pending_coinbase t
            -> 'pending_coinbase' t
        end
      end]

      val typ :
           ('pending_coinbase_var, 'pending_coinbase) Tick.Typ.t
        -> ('pending_coinbase_var t, 'pending_coinbase t) Tick.Typ.t
    end

    type 'pending_coinbase poly = 'pending_coinbase Poly.t =
      { source : 'pending_coinbase; target : 'pending_coinbase }
    [@@deriving sexp, hash, compare, equal, fields, yojson]

    [%%versioned:
    module Stable : sig
      module V1 : sig
        type t = Pending_coinbase.Stack_versioned.Stable.V1.t Poly.Stable.V1.t
        [@@deriving compare, equal, hash, sexp, yojson]
      end
    end]

    type var = Pending_coinbase.Stack.var Poly.t

    open Tick

    val typ : (var, t) Typ.t

    val to_input : t -> Field.t Random_oracle.Input.Chunked.t

    val var_to_input : var -> Field.Var.t Random_oracle.Input.Chunked.t
  end

  module Poly : sig
    [%%versioned:
    module Stable : sig
      module V3 : sig
        type ( 'ledger_hash
             , 'amount
             , 'pending_coinbase
             , 'fee_excess
             , 'sok_digest
             , 'local_state
             , 'length )
             t =
          { source :
              ( 'ledger_hash
              , 'pending_coinbase
              , 'local_state
              , 'fee_excess
              , 'amount
              , 'length )
              Registers.Stable.V2.t
          ; target :
              ( 'ledger_hash
              , 'pending_coinbase
              , 'local_state
              , 'fee_excess
              , 'amount
              , 'length )
              Registers.Stable.V2.t
          ; connecting_ledger_left : 'ledger_hash
          ; connecting_ledger_right : 'ledger_hash
          ; sok_digest : 'sok_digest
          }
        [@@deriving compare, equal, hash, sexp, yojson]
      end

      module V2 : sig
        type ( 'ledger_hash
             , 'amount
             , 'pending_coinbase
             , 'fee_excess
             , 'sok_digest
             , 'local_state )
             t =
          { source :
              ( 'ledger_hash
              , 'pending_coinbase
              , 'local_state )
              Registers.Stable.V1.t
          ; target :
              ( 'ledger_hash
              , 'pending_coinbase
              , 'local_state )
              Registers.Stable.V1.t
          ; connecting_ledger_left : 'ledger_hash
          ; connecting_ledger_right : 'ledger_hash
          ; supply_increase : 'amount
          ; fee_excess : 'fee_excess
          ; sok_digest : 'sok_digest
          }
        [@@deriving compare, equal, hash, sexp, yojson]
      end
    end]

    val with_empty_local_state :
         source_total_currency:'amount
      -> target_total_currency:'amount
      -> source_ledger_after_coinbase:'ledger_hash
      -> target_ledger_after_coinbase:'ledger_hash
      -> source_total_supply_after_coinbase:'amount
      -> target_total_supply_after_coinbase:'amount
      -> source_blockchain_snarked_up_to_height:'length
      -> target_blockchain_snarked_up_to_height:'length
      -> source_fee_excess:'fee_excess
      -> target_fee_excess:'fee_excess
      -> sok_digest:'sok_digest
      -> source_first_pass_ledger:'ledger_hash
      -> target_first_pass_ledger:'ledger_hash
      -> source_second_pass_ledger:'ledger_hash
      -> target_second_pass_ledger:'ledger_hash
      -> connecting_ledger_left:'ledger_hash
      -> connecting_ledger_right:'ledger_hash
      -> pending_coinbase_stack_state:
           'pending_coinbase Pending_coinbase_stack_state.poly
      -> ( 'ledger_hash
         , 'amount
         , 'pending_coinbase
         , 'fee_excess
         , 'sok_digest
         , Mina_transaction_logic.Zkapp_command_logic.Local_state.Value.t
         , 'length )
         t

    val drop_sok :
         ( 'ledger_hash
         , 'amount
         , 'pending_coinbase
         , 'fee_excess
         , 'sok_digest
         , 'local_state
         , 'length )
         t
      -> ( 'ledger_hash
         , 'amount
         , 'pending_coinbase
         , 'fee_excess
         , unit
         , 'local_state
         , 'length )
         t
  end

  module Statement_ledgers : sig
    type 'a t =
      { first_pass_ledger_source : 'a
      ; first_pass_ledger_target : 'a
      ; second_pass_ledger_source : 'a
      ; second_pass_ledger_target : 'a
      ; connecting_ledger_left : 'a
      ; connecting_ledger_right : 'a
      ; local_state_ledger_source : 'a
      ; local_state_ledger_target : 'a
      }
    [@@deriving compare, equal, hash, sexp, yojson]

    val of_statement :
         ( 'a
         , _
         , _
         , _
         , _
         , ( _
           , _
           , _
           , 'a
           , _
           , _
           , _
           , _ )
           Mina_transaction_logic.Zkapp_command_logic.Local_state.t
         , Mina_numbers.Length.Checked.t )
         Poly.t
      -> 'a t
  end

  [%%versioned:
  module Stable : sig
    module V3 : sig
      type t =
        ( Frozen_ledger_hash.Stable.V1.t
        , Amount.Stable.V1.t
        , Pending_coinbase.Stack_versioned.Stable.V1.t
        , Fee_excess.Stable.V2.t
        , unit
        , Local_state.Stable.V2.t
        , Mina_numbers.Length.Stable.V1.t )
        Poly.Stable.V3.t
      [@@deriving compare, equal, hash, sexp, yojson]
    end

    module V2 : sig
      type t =
        ( Frozen_ledger_hash.Stable.V1.t
        , (Amount.Stable.V1.t, Sgn.Stable.V1.t) Signed_poly.Stable.V1.t
        , Pending_coinbase.Stack_versioned.Stable.V1.t
        , Fee_excess.Stable.V1.t
        , unit
        , Local_state.Stable.V1.t )
        Poly.Stable.V2.t
      [@@deriving compare, equal, hash, sexp, yojson]

      val to_latest : t -> V3.t

      val to_input : t -> Tick.Field.t Random_oracle.Input.Chunked.t
    end
  end]

  type var =
    ( Frozen_ledger_hash.var
    , Currency.Amount.var
    , Pending_coinbase.Stack.var
    , Fee_excess.var
    , unit
    , Local_state.Checked.t
    , Mina_numbers.Length.Checked.t )
    Poly.t

  val typ : (var, t) Tick.Typ.t

  type display =
    (string, string, string, string, unit, Local_state.display, string) Poly.t

  val display : Stable.Latest.t -> display

  val genesis :
       genesis_ledger_hash:Frozen_ledger_hash.t
    -> genesis_total_currency:Currency.Amount.t
    -> genesis_height:Mina_numbers.Length.t
    -> t

  val to_input : t -> Tick.Field.t Random_oracle.Input.Chunked.t

  val to_field_elements : t -> Tick.Field.t array

  module Checked : sig
    type t = var

    val to_input :
      var -> Tick.Field.Var.t Random_oracle.Input.Chunked.t Tick.Checked.t

    (* This is actually a checked function. *)
    val to_field_elements : var -> Tick.Field.Var.t array
  end

  module With_sok : sig
    [%%versioned:
    module Stable : sig
      module V3 : sig
        type t =
          ( Frozen_ledger_hash.Stable.V1.t
          , Amount.Stable.V1.t
          , Pending_coinbase.Stack_versioned.Stable.V1.t
          , Fee_excess.Stable.V2.t
          , Sok_message.Digest.Stable.V1.t
          , Local_state.Stable.V2.t
          , Mina_numbers.Length.Stable.V1.t )
          Poly.Stable.V3.t
        [@@deriving compare, equal, hash, sexp, yojson]
      end

      module V2 : sig
        type t =
          ( Frozen_ledger_hash.Stable.V1.t
          , (Amount.Stable.V1.t, Sgn.Stable.V1.t) Signed_poly.Stable.V1.t
          , Pending_coinbase.Stack_versioned.Stable.V1.t
          , Fee_excess.Stable.V1.t
          , Sok_message.Digest.Stable.V1.t
          , Local_state.Stable.V1.t )
          Poly.Stable.V2.t
        [@@deriving compare, equal, hash, sexp, yojson]

        val to_latest : t -> V3.t
      end
    end]

    type display =
      ( string
      , string
      , string
      , string
      , string
      , Local_state.display
      , string )
      Poly.t

    val display : Stable.Latest.t -> display

    val genesis :
         genesis_ledger_hash:Frozen_ledger_hash.t
      -> genesis_total_currency:Currency.Amount.t
      -> genesis_height:Mina_numbers.Length.t
      -> t

    type var =
      ( Frozen_ledger_hash.var
      , Amount.var
      , Pending_coinbase.Stack.var
      , Fee_excess.var
      , Sok_message.Digest.Checked.t
      , Local_state.Checked.t
      , Mina_numbers.Length.Checked.t )
      Poly.t

    val typ : (var, t) Tick.Typ.t

    val to_field_elements : t -> Tick.Field.t array
  end

  val gen : t Quickcheck.Generator.t

  val valid_ledgers_at_merge_checked :
       Frozen_ledger_hash.var Statement_ledgers.t
    -> Frozen_ledger_hash.var Statement_ledgers.t
    -> Tick.Boolean.var

  val merge : t -> t -> t Or_error.t

  val snarked_ledger_hash :
    ('ledger_hash, _, _, _, _, _, _) Poly.t -> 'ledger_hash

  include Hashable.S_binable with type t := t

  include Comparable.S with type t := t
end
