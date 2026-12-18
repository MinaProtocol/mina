open Core_kernel
open Mina_base

module Poly = struct
  [%%versioned
  module Stable = struct
    module V1 = struct
      type ( 'blockchain_state
           , 'consensus_transition
           , 'pending_coinbase_update )
           t =
        { blockchain_state : 'blockchain_state
        ; consensus_transition : 'consensus_transition
        ; pending_coinbase_update : 'pending_coinbase_update
        }
      [@@deriving to_yojson, sexp, fields, hlist]
    end
  end]
end

module Blockchain_state_inputs = struct
  module Poly = struct
    [%%versioned
    module Stable = struct
      module V1 = struct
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
        [@@deriving to_yojson, sexp, hlist]
      end
    end]
  end

  module Value = struct
    [%%versioned
    module Stable = struct
      module V1 = struct
        type t =
          ( Staged_ledger_hash.Non_snark.Stable.V2.t
          , Ledger_hash.Stable.V1.t
          , Currency.Amount.Stable.V1.t
          , Mina_numbers.Index.Stable.V1.t
          , Block_time.Stable.V1.t
          , Consensus.Body_reference.Stable.V1.t )
          Poly.Stable.V1.t
        [@@deriving sexp, to_yojson]

        let to_latest = Fn.id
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

  let typ : (var, Value.t) Snark_params.Tick.Typ.t =
    Snark_params.Tick.Typ.of_hlistable
      [ Staged_ledger_hash.Non_snark.typ
      ; Ledger_hash.typ
      ; Currency.Amount.typ
      ; Mina_numbers.Index.typ
      ; Block_time.Checked.typ
      ; Consensus.Body_reference.typ
      ]
      ~var_to_hlist:Poly.to_hlist ~var_of_hlist:Poly.of_hlist
      ~value_to_hlist:Poly.to_hlist ~value_of_hlist:Poly.of_hlist

  let of_blockchain_state (t : Blockchain_state.Value.t) : Value.t =
    { non_snark_staged_ledger_hash =
        Staged_ledger_hash.non_snark t.staged_ledger_hash
    ; staged_ledger_ledger_hash =
        Staged_ledger_hash.ledger_hash t.staged_ledger_hash
    ; staged_total_supply = t.staged_total_supply
    ; pending_coinbase_stack_index = t.pending_coinbase_stack_index
    ; timestamp = t.timestamp
    ; body_reference = t.body_reference
    }
end

module Value = struct
  [%%versioned
  module Stable = struct
    module V3 = struct
      type t =
        ( Blockchain_state_inputs.Value.Stable.V1.t
        , Consensus.Data.Consensus_transition.Value.Stable.V1.t
        , Pending_coinbase.Update.Stable.V2.t )
        Poly.Stable.V1.t
      [@@deriving sexp, to_yojson]

      let to_latest = Fn.id
    end

    module V2 = struct
      type t =
        ( Blockchain_state.Value.Stable.V2.t
        , Consensus.Data.Consensus_transition.Value.Stable.V1.t
        , Pending_coinbase.Update.Stable.V1.t )
        Poly.Stable.V1.t
      [@@deriving sexp, to_yojson]

      let to_latest (t : t) : Latest.t =
        { blockchain_state =
            Blockchain_state_inputs.of_blockchain_state
              (Blockchain_state.Value.Stable.V2.to_latest t.blockchain_state)
        ; consensus_transition = t.consensus_transition
        ; pending_coinbase_update =
            Pending_coinbase.Update.Stable.V1.to_latest
              t.pending_coinbase_update
        }
    end
  end]
end

[%%define_locally
Poly.
  ( blockchain_state
  , consensus_transition
  , pending_coinbase_update
  , to_hlist
  , of_hlist )]

type value = Value.t

type blockchain_state_var = Blockchain_state_inputs.var

type var =
  ( blockchain_state_var
  , Consensus.Data.Consensus_transition.var
  , Pending_coinbase.Update.var )
  Poly.t

let create_value ~blockchain_state ~consensus_transition
    ~pending_coinbase_update () : Value.t =
  { blockchain_state =
      Blockchain_state_inputs.of_blockchain_state blockchain_state
  ; consensus_transition
  ; pending_coinbase_update
  }

let genesis ~constraint_constants ~consensus_constants ~genesis_ledger
    ~genesis_body_reference : value =
  let genesis_total_currency =
    Consensus.Genesis_data.genesis_ledger_total_currency ~ledger:genesis_ledger
  in
  let genesis_ledger = Lazy.force genesis_ledger in
  { Poly.blockchain_state =
      Blockchain_state_inputs.of_blockchain_state
        (Blockchain_state.genesis ~constraint_constants ~consensus_constants
           ~fork:None
           ~genesis_ledger_hash:(Mina_ledger.Ledger.merkle_root genesis_ledger)
           ~genesis_total_currency ~genesis_body_reference )
  ; consensus_transition = Consensus.Data.Consensus_transition.genesis
  ; pending_coinbase_update = Pending_coinbase.Update.genesis
  }

let typ =
  let open Snark_params.Tick.Typ in
  of_hlistable ~var_to_hlist:to_hlist ~var_of_hlist:of_hlist
    ~value_to_hlist:to_hlist ~value_of_hlist:of_hlist
    [ Blockchain_state_inputs.typ
    ; Consensus.Data.Consensus_transition.typ
    ; Pending_coinbase.Update.typ
    ]
