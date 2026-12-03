module Local_state = struct
  module V2 = struct
    type ( 'stack_frame
         , 'call_stack
         , 'signed_amount
         , 'ledger
         , 'bool
         , 'comm
         , 'length
         , 'failure_status_tbl )
         t =
      { stack_frame : 'stack_frame
      ; call_stack : 'call_stack
      ; transaction_commitment : 'comm
      ; full_transaction_commitment : 'comm
      ; excess : 'signed_amount
      ; supply_increase : 'signed_amount
      ; active_stake_increase : 'signed_amount
      ; ledger : 'ledger
      ; success : 'bool
      ; account_update_index : 'length
      ; failure_status_tbl : 'failure_status_tbl
      ; will_succeed : 'bool
      }
  end

  module V1 = struct
    type ( 'stack_frame
         , 'call_stack
         , 'signed_amount
         , 'ledger
         , 'bool
         , 'comm
         , 'length
         , 'failure_status_tbl )
         t =
      { stack_frame : 'stack_frame
      ; call_stack : 'call_stack
      ; transaction_commitment : 'comm
      ; full_transaction_commitment : 'comm
      ; excess : 'signed_amount
      ; supply_increase : 'signed_amount
      ; ledger : 'ledger
      ; success : 'bool
      ; account_update_index : 'length
      ; failure_status_tbl : 'failure_status_tbl
      ; will_succeed : 'bool
      }
  end

  module Value = struct
    module V2 = struct
      type t =
        ( Mina_base.Stack_frame.Digest.V1.t
        , Mina_base.Call_stack_digest.V1.t
        , (Currency.Amount.V1.t, Sgn_type.Sgn.V1.t) Signed_poly.V1.t
        , Mina_base.Ledger_hash.V1.t
        , bool
        , Mina_base.Zkapp_command.Transaction_commitment.V1.t
        , Mina_numbers.Index.V1.t
        , Mina_base.Transaction_status.Failure.Collection.V1.t )
        V2.t
    end

    module V1 = struct
      type t =
        ( Mina_base.Stack_frame.Digest.V1.t
        , Mina_base.Call_stack_digest.V1.t
        , (Currency.Amount.V1.t, Sgn_type.Sgn.V1.t) Signed_poly.V1.t
        , Mina_base.Ledger_hash.V1.t
        , bool
        , Mina_base.Zkapp_command.Transaction_commitment.V1.t
        , Mina_numbers.Index.V1.t
        , Mina_base.Transaction_status.Failure.Collection.V1.t )
        V1.t
    end
  end
end
