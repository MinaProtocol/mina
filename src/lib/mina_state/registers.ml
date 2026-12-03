open Core
open Mina_base
module Impl = Pickles.Impls.Step

[%%versioned
module Stable = struct
  module V2 = struct
    type ( 'ledger
         , 'pending_coinbase_stack
         , 'local_state
         , 'fee_excess
         , 'amount
         , 'length )
         t =
          ( 'ledger
          , 'pending_coinbase_stack
          , 'local_state
          , 'fee_excess
          , 'amount
          , 'length )
          Mina_wire_types.Mina_state.Registers.V2.t =
      { first_pass_ledger : 'ledger
      ; second_pass_ledger : 'ledger
      ; pending_coinbase_stack : 'pending_coinbase_stack
      ; local_state : 'local_state
      ; fee_excess : 'fee_excess
      ; total_currency : 'amount
      ; ledger_after_coinbase : 'ledger
      ; total_supply_after_coinbase : 'amount
      ; blockchain_snarked_up_to_height : 'length
      }
    [@@deriving compare, equal, hash, sexp, yojson, hlist, fields]
  end

  module V1 = struct
    type ('ledger, 'pending_coinbase_stack, 'local_state) t =
          ( 'ledger
          , 'pending_coinbase_stack
          , 'local_state )
          Mina_wire_types.Mina_state.Registers.V1.t =
      { first_pass_ledger : 'ledger
      ; second_pass_ledger : 'ledger
      ; pending_coinbase_stack : 'pending_coinbase_stack
      ; local_state : 'local_state
      }
    [@@deriving compare, equal, hash, sexp, yojson, hlist, fields]

    let to_input
        { first_pass_ledger
        ; second_pass_ledger
        ; pending_coinbase_stack
        ; local_state
        } =
      Array.reduce_exn ~f:Random_oracle.Input.Chunked.append
        [| Frozen_ledger_hash.to_input first_pass_ledger
         ; Frozen_ledger_hash.to_input second_pass_ledger
         ; Pending_coinbase.Stack.to_input pending_coinbase_stack
         ; Local_state.to_input_v1 local_state
        |]
  end
end]

let gen =
  let open Quickcheck.Generator.Let_syntax in
  let%map first_pass_ledger = Frozen_ledger_hash.gen
  and second_pass_ledger = Frozen_ledger_hash.gen
  and pending_coinbase_stack = Pending_coinbase.Stack.gen
  and local_state = Local_state.gen
  and fee_excess = Fee_excess.gen
  and total_currency = Currency.Amount.gen
  and ledger_after_coinbase = Frozen_ledger_hash.gen
  and total_supply_after_coinbase = Currency.Amount.gen
  and blockchain_snarked_up_to_height = Mina_numbers.Length.gen in
  { first_pass_ledger
  ; second_pass_ledger
  ; pending_coinbase_stack
  ; local_state
  ; fee_excess
  ; total_currency
  ; ledger_after_coinbase
  ; total_supply_after_coinbase
  ; blockchain_snarked_up_to_height
  }

let to_input
    { first_pass_ledger
    ; second_pass_ledger
    ; pending_coinbase_stack
    ; local_state
    ; fee_excess
    ; total_currency
    ; ledger_after_coinbase
    ; total_supply_after_coinbase
    ; blockchain_snarked_up_to_height
    } =
  Array.reduce_exn ~f:Random_oracle.Input.Chunked.append
    [| Frozen_ledger_hash.to_input first_pass_ledger
     ; Frozen_ledger_hash.to_input second_pass_ledger
     ; Pending_coinbase.Stack.to_input pending_coinbase_stack
     ; Local_state.to_input local_state
     ; Fee_excess.to_input fee_excess
     ; Currency.Amount.to_input total_currency
     ; Frozen_ledger_hash.to_input ledger_after_coinbase
     ; Currency.Amount.to_input total_supply_after_coinbase
     ; Mina_numbers.Length.to_input blockchain_snarked_up_to_height
    |]

let typ spec =
  Impl.Typ.of_hlistable spec ~var_to_hlist:to_hlist ~var_of_hlist:of_hlist
    ~value_to_hlist:to_hlist ~value_of_hlist:of_hlist

module Value = struct
  type t =
    ( Frozen_ledger_hash.t
    , Pending_coinbase.Stack.t
    , Local_state.t
    , Fee_excess.t
    , Currency.Amount.t
    , Mina_numbers.Length.t )
    Stable.Latest.t
  [@@deriving compare, equal, sexp, yojson, hash]

  let connected t t' =
    let module Without_pending_coinbase_stack = struct
      type t =
        ( Frozen_ledger_hash.t
        , unit
        , Local_state.t
        , Fee_excess.t
        , Currency.Amount.t
        , Mina_numbers.Length.t )
        Stable.Latest.t
      [@@deriving compare, equal, sexp, yojson, hash]
    end in
    Without_pending_coinbase_stack.equal
      { t with pending_coinbase_stack = () }
      { t' with pending_coinbase_stack = () }
    && Pending_coinbase.Stack.connected ~first:t.pending_coinbase_stack
         ~second:t'.pending_coinbase_stack ()
end

module Checked = struct
  type nonrec t =
    ( Ledger_hash.var
    , Pending_coinbase.Stack.var
    , Local_state.Checked.t
    , Fee_excess.var
    , Currency.Amount.var
    , Mina_numbers.Length.Checked.t )
    t

  let to_input
      { first_pass_ledger
      ; second_pass_ledger
      ; pending_coinbase_stack
      ; local_state
      ; fee_excess
      ; total_currency
      ; ledger_after_coinbase
      ; total_supply_after_coinbase
      ; blockchain_snarked_up_to_height
      } =
    let open Snark_params.Tick.Checked.Let_syntax in
    let%map fee_excess = Fee_excess.to_input_checked fee_excess in
    Array.reduce_exn ~f:Random_oracle.Input.Chunked.append
      [| Frozen_ledger_hash.var_to_input first_pass_ledger
       ; Frozen_ledger_hash.var_to_input second_pass_ledger
       ; Pending_coinbase.Stack.var_to_input pending_coinbase_stack
       ; Local_state.Checked.to_input local_state
       ; fee_excess
       ; Currency.Amount.var_to_input total_currency
       ; Frozen_ledger_hash.var_to_input ledger_after_coinbase
       ; Currency.Amount.var_to_input total_supply_after_coinbase
       ; Mina_numbers.Length.Checked.to_input blockchain_snarked_up_to_height
      |]

  let equal t1 t2 =
    let ( ! ) eq x1 x2 = Impl.run_checked (eq x1 x2) in
    let f eq acc field = eq (Field.get field t1) (Field.get field t2) :: acc in
    Fields.fold ~init:[]
      ~first_pass_ledger:(f !Frozen_ledger_hash.equal_var)
      ~second_pass_ledger:(f !Frozen_ledger_hash.equal_var)
      ~pending_coinbase_stack:(f !Pending_coinbase.Stack.equal_var)
      ~local_state:(fun acc f ->
        Local_state.Checked.equal' (Field.get f t1) (Field.get f t2) @ acc )
      ~fee_excess:(f !Fee_excess.equal_checked)
      ~total_currency:(f !Currency.Amount.equal_var)
      ~ledger_after_coinbase:(f !Frozen_ledger_hash.equal_var)
      ~total_supply_after_coinbase:(f !Currency.Amount.equal_var)
      ~blockchain_snarked_up_to_height:(f !Mina_numbers.Length.Checked.equal)
    |> Impl.Boolean.all
end
