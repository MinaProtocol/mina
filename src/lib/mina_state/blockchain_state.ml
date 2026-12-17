open Core_kernel
open Mina_base
open Snark_params.Tick
open Currency

module Poly = struct
  [%%versioned
  module Stable = struct
    module V3 = struct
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
              (* The supply the staged ledger this block produced leaves in
                 circulation. Distinct from consensus's [total_currency], which
                 is the supply of the *snarked* ledger and lags by everything
                 in the scan state; that one, not this, is what stake
                 fractions are measured against. *)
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

    module V2 = struct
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

[%%define_locally
Poly.
  ( staged_ledger_hash
  , staged_total_supply
  , pending_coinbase_stack_index
  , genesis_ledger_hash
  , timestamp
  , body_reference
  , ledger_proof_statement
  , to_hlist
  , of_hlist )]

let snarked_ledger_hash (t : _ Poly.t) =
  Snarked_ledger_state.snarked_ledger_hash t.ledger_proof_statement

let snarked_local_state (t : _ Poly.t) =
  t.ledger_proof_statement.target.local_state

module Value = struct
  [%%versioned
  module Stable = struct
    module V3 = struct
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

      let to_latest = Fn.id
    end

    module V2 = struct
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

      let to_latest
          ({ staged_ledger_hash
           ; genesis_ledger_hash
           ; ledger_proof_statement
           ; timestamp
           ; body_reference
           } :
            t ) : Latest.t =
        let ledger_proof_statement =
          Snarked_ledger_state.Stable.V2.to_latest ledger_proof_statement
        in
        { staged_ledger_hash =
            Staged_ledger_hash.Stable.V1.to_latest staged_ledger_hash
        ; staged_total_supply =
            ledger_proof_statement.target.total_supply_after_coinbase
        ; pending_coinbase_stack_index = Mina_numbers.Index.zero
        ; genesis_ledger_hash
        ; ledger_proof_statement
        ; timestamp
        ; body_reference
        }

      let to_input
          ({ staged_ledger_hash
           ; genesis_ledger_hash
           ; timestamp
           ; body_reference
           ; ledger_proof_statement
           } :
            t ) =
        let open Random_oracle.Input.Chunked in
        List.reduce_exn ~f:append
          [ Staged_ledger_hash.Stable.V1.to_input staged_ledger_hash
          ; Frozen_ledger_hash.to_input genesis_ledger_hash
          ; Snarked_ledger_state.Stable.V2.to_input ledger_proof_statement
          ; Block_time.to_input timestamp
          ; Consensus.Body_reference.to_input body_reference
          ]
    end
  end]
end

type var =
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

let staged_ledger_ledger_hash (t : Value.t) =
  Staged_ledger_hash.ledger_hash t.staged_ledger_hash

let blockchain_snarked_up_to_height (t : Value.t) =
  t.ledger_proof_statement.target.blockchain_snarked_up_to_height

let create_value ~staged_ledger_hash ~staged_total_supply
    ~pending_coinbase_stack_index ~genesis_ledger_hash ~timestamp
    ~body_reference ~ledger_proof_statement =
  { Poly.staged_ledger_hash
  ; staged_total_supply
  ; pending_coinbase_stack_index
  ; timestamp
  ; genesis_ledger_hash
  ; body_reference
  ; ledger_proof_statement
  }

let typ : (var, Value.t) Typ.t =
  Typ.of_hlistable
    [ Staged_ledger_hash.typ
    ; Currency.Amount.typ
    ; Mina_numbers.Index.typ
    ; Frozen_ledger_hash.typ
    ; Snarked_ledger_state.typ
    ; Block_time.Checked.typ
    ; Consensus.Body_reference.typ
    ]
    ~var_to_hlist:to_hlist ~var_of_hlist:of_hlist ~value_to_hlist:to_hlist
    ~value_of_hlist:of_hlist

module Impl = Pickles.Impls.Step

let var_to_input
    ({ staged_ledger_hash
     ; staged_total_supply
     ; pending_coinbase_stack_index
     ; genesis_ledger_hash
     ; timestamp
     ; body_reference
     ; ledger_proof_statement
     } :
      var ) : Field.Var.t Random_oracle.Input.Chunked.t Checked.t =
  let open Random_oracle.Input.Chunked in
  let open Checked.Let_syntax in
  let%map ledger_proof_statement =
    Snarked_ledger_state.Checked.to_input ledger_proof_statement
  in
  List.reduce_exn ~f:append
    [ Staged_ledger_hash.var_to_input staged_ledger_hash
    ; Currency.Amount.var_to_input staged_total_supply
    ; Mina_numbers.Index.Checked.to_input pending_coinbase_stack_index
    ; Frozen_ledger_hash.var_to_input genesis_ledger_hash
    ; ledger_proof_statement
    ; Block_time.Checked.to_input timestamp
    ; Consensus.Body_reference.var_to_input body_reference
    ]

let to_input
    ({ staged_ledger_hash
     ; staged_total_supply
     ; pending_coinbase_stack_index
     ; genesis_ledger_hash
     ; timestamp
     ; body_reference
     ; ledger_proof_statement
     } :
      Value.t ) =
  let open Random_oracle.Input.Chunked in
  List.reduce_exn ~f:append
    [ Staged_ledger_hash.to_input staged_ledger_hash
    ; Currency.Amount.to_input staged_total_supply
    ; Mina_numbers.Index.to_input pending_coinbase_stack_index
    ; Frozen_ledger_hash.to_input genesis_ledger_hash
    ; Snarked_ledger_state.to_input ledger_proof_statement
    ; Block_time.to_input timestamp
    ; Consensus.Body_reference.to_input body_reference
    ]

let set_timestamp t timestamp = { t with Poly.timestamp }

let negative_one
    ~(constraint_constants : Genesis_constants.Constraint_constants.t)
    ~(consensus_constants : Consensus.Constants.t)
    ~(fork : Genesis_constants.Fork_constants.t option) ~genesis_ledger_hash
    ~genesis_total_currency ~genesis_body_reference : Value.t =
  { staged_ledger_hash =
      Staged_ledger_hash.genesis ~constraint_constants ~genesis_ledger_hash
      (*Nothing is staged at genesis, so the staged supply is the snarked one.*)
  ; staged_total_supply = genesis_total_currency
  ; pending_coinbase_stack_index = Mina_numbers.Index.zero
  ; genesis_ledger_hash
  ; ledger_proof_statement =
      Snarked_ledger_state.genesis ~genesis_ledger_hash ~genesis_total_currency
        ~genesis_height:
          (*The genesis block's height, which follows the fork point's, if
            any: the genesis ledger is that block's ledger.*)
          (Mina_numbers.Length.succ
             (Option.value_map fork ~default:Mina_numbers.Length.zero
                ~f:(fun { blockchain_length; _ } -> blockchain_length) ) )
  ; timestamp = consensus_constants.genesis_state_timestamp
  ; body_reference = genesis_body_reference
  }

(* negative_one and genesis blockchain states are equivalent *)
let genesis = negative_one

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

let display
    ({ staged_ledger_hash
     ; staged_total_supply
     ; pending_coinbase_stack_index
     ; genesis_ledger_hash
     ; ledger_proof_statement
     ; timestamp
     ; body_reference
     } :
      Value.t ) : display =
  { Poly.staged_ledger_hash =
      Visualization.display_prefix_of_string @@ Ledger_hash.to_base58_check
      @@ Staged_ledger_hash.ledger_hash staged_ledger_hash
  ; staged_total_supply = Currency.Amount.to_string staged_total_supply
  ; pending_coinbase_stack_index =
      Mina_numbers.Index.to_string pending_coinbase_stack_index
  ; genesis_ledger_hash =
      Visualization.display_prefix_of_string
      @@ Frozen_ledger_hash.to_base58_check @@ genesis_ledger_hash
  ; ledger_proof_statement = Snarked_ledger_state.display ledger_proof_statement
  ; timestamp =
      ( match Block_time.to_time_exn timestamp with
      | t ->
          Time.to_string_trimmed ~zone:Time.Zone.utc t
      | exception _ ->
          Block_time.to_string_exn timestamp )
  ; body_reference =
      Visualization.display_prefix_of_string
      @@ Consensus.Body_reference.to_hex body_reference
  }
