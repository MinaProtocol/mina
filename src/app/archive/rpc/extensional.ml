(* extensional.ml -- extensional representations of archive db data *)

open Core_kernel
open Mina_base
open Mina_transaction
open Signature_lib

(* the tables in the archive db uses foreign keys to refer to other
   tables; the types here fills in the data from those other tables, using
   their native OCaml types to assure the validity of the data
*)

module User_command = struct
  [%%versioned
  module Stable = struct
    module V2 = struct
      (* for `command_type` and `status`, a string is enough
         in any case, there aren't existing string conversions for the
         original OCaml types

         The versioned modules in Transaction_hash.Stable don't have yojson functions
         it would be difficult to add them, so we just use the ones for the
          top-level Transaction.t
      *)
      type t =
        { sequence_no : int
        ; command_type : Mina_stdlib.Bounded_types.String.Stable.V1.t
        ; fee_payer : Public_key.Compressed.Stable.V1.t
        ; source : Public_key.Compressed.Stable.V1.t
        ; receiver : Public_key.Compressed.Stable.V1.t
        ; nonce : Account.Nonce.Stable.V1.t
        ; amount : Currency.Amount.Stable.V1.t option
        ; fee : Currency.Fee.Stable.V1.t
        ; valid_until :
            Mina_numbers.Global_slot_since_genesis.Stable.V1.t option
        ; memo : Signed_command_memo.Stable.V1.t
        ; hash : Transaction_hash.Stable.V1.t
              [@to_yojson Transaction_hash.to_yojson]
              [@of_yojson Transaction_hash.of_yojson]
        ; status : Mina_stdlib.Bounded_types.String.Stable.V1.t
        ; failure_reason : Transaction_status.Failure.Stable.V2.t option
        }
      [@@deriving yojson, equal]

      let to_latest = Fn.id
    end
  end]

  (* fee_payer and source are always the same, so we omit the duplication here *)
  let accounts_referenced { fee_payer; receiver; _ } =
    [ Account_id.create fee_payer Token_id.default
    ; Account_id.create receiver Token_id.default
    ]
end

module Internal_command = struct
  [%%versioned
  module Stable = struct
    module V3 = struct
      type t =
        { sequence_no : int
        ; secondary_sequence_no : int
        ; command_type : Mina_stdlib.Bounded_types.String.Stable.V1.t
        ; receiver : Public_key.Compressed.Stable.V1.t
        ; fee : Currency.Fee.Stable.V1.t
        ; hash : Transaction_hash.Stable.V1.t
              [@to_yojson Transaction_hash.to_yojson]
              [@of_yojson Transaction_hash.of_yojson]
        ; status : Mina_stdlib.Bounded_types.String.Stable.V1.t
        ; failure_reason : Transaction_status.Failure.Stable.V2.t option
        ; fee_remainder : Currency.Fee.Stable.V1.t option
        }
      [@@deriving yojson, equal]

      let to_latest = Fn.id
    end

    module V2 = struct
      (* for `command_type`, a string is enough
         no existing string conversion for the original OCaml type
      *)
      type t =
        { sequence_no : int
        ; secondary_sequence_no : int
        ; command_type : Mina_stdlib.Bounded_types.String.Stable.V1.t
        ; receiver : Public_key.Compressed.Stable.V1.t
        ; fee : Currency.Fee.Stable.V1.t
        ; hash : Transaction_hash.Stable.V1.t
              [@to_yojson Transaction_hash.to_yojson]
              [@of_yojson Transaction_hash.of_yojson]
        ; status : Mina_stdlib.Bounded_types.String.Stable.V1.t
        ; failure_reason : Transaction_status.Failure.Stable.V2.t option
        }
      [@@deriving yojson, equal]

      let to_latest
          ({ sequence_no
           ; secondary_sequence_no
           ; command_type
           ; receiver
           ; fee
           ; hash
           ; status
           ; failure_reason
           } :
            t ) : Latest.t =
        { sequence_no
        ; secondary_sequence_no
        ; command_type
        ; receiver
        ; fee
        ; hash
        ; status
        ; failure_reason
        ; fee_remainder = None
        }
    end
  end]

  let account_referenced { receiver; _ } =
    Account_id.create receiver Token_id.default
end

(* for fee payer and account updates, authorizations are omitted; signatures, proofs not in archive db *)
module Zkapp_command = struct
  [%%versioned
  module Stable = struct
    module V2 = struct
      type t =
        { sequence_no : int
        ; fee_payer : Account_update.Body.Fee_payer.Stable.V1.t
        ; account_updates : Account_update.Body.Simple.Stable.V2.t list
        ; memo : Signed_command_memo.Stable.V1.t
        ; hash : Transaction_hash.Stable.V1.t
              [@to_yojson Transaction_hash.to_yojson]
              [@of_yojson Transaction_hash.of_yojson]
        ; status : Mina_stdlib.Bounded_types.String.Stable.V1.t
        ; failure_reasons :
            Transaction_status.Failure.Collection.Display.Stable.V1.t option
        }
      [@@deriving yojson, equal]

      let to_latest = Fn.id
    end
  end]

  let accounts_referenced { fee_payer; account_updates; _ } =
    Account_id.create fee_payer.public_key Token_id.default
    :: List.map account_updates ~f:(fun { public_key; token_id; _ } ->
           Account_id.create public_key token_id )
end

module Block = struct
  [%%versioned
  module Stable = struct
    [@@@with_versioned_json]

    module V4 = struct
      (* in accounts_accessed, the int is the ledger index
         in tokens_used, the account id is the token owner
      *)
      type t =
        { state_hash : State_hash.Stable.V1.t
        ; parent_hash : State_hash.Stable.V1.t
        ; creator : Public_key.Compressed.Stable.V1.t
        ; block_winner : Public_key.Compressed.Stable.V1.t
        ; last_vrf_output : Consensus_vrf.Output.Truncated.Stable.V1.t
        ; snarked_ledger_hash : Frozen_ledger_hash.Stable.V1.t
        ; staking_epoch_data : Mina_base.Epoch_data.Value.Stable.V1.t
        ; next_epoch_data : Mina_base.Epoch_data.Value.Stable.V1.t
        ; min_window_density : Mina_numbers.Length.Stable.V1.t
        ; total_currency : Currency.Amount.Stable.V1.t
        ; sub_window_densities : Mina_numbers.Length.Stable.V1.t list
        ; ledger_hash : Ledger_hash.Stable.V1.t
        ; height : Unsigned_extended.UInt32.Stable.V1.t
        ; global_slot_since_hard_fork :
            Mina_numbers.Global_slot_since_hard_fork.Stable.V1.t
        ; global_slot_since_genesis :
            Mina_numbers.Global_slot_since_genesis.Stable.V1.t
        ; timestamp : Block_time.Stable.V1.t
        ; user_cmds : User_command.Stable.V2.t list
        ; internal_cmds : Internal_command.Stable.V3.t list
        ; zkapp_cmds : Zkapp_command.Stable.V2.t list
        ; protocol_version : Protocol_version.Stable.V2.t
        ; proposed_protocol_version : Protocol_version.Stable.V2.t option
        ; chain_status : Chain_status.Stable.V1.t
        ; accounts_accessed : (int * Account.Stable.V4.t) list
        ; accounts_created :
            (Account_id.Stable.V2.t * Currency.Fee.Stable.V1.t) list
        ; tokens_used :
            (Token_id.Stable.V2.t * Account_id.Stable.V2.t option) list
        }
      [@@deriving yojson, equal]

      let to_latest = Fn.id
    end

    module V3 = struct
      (* in accounts_accessed, the int is the ledger index
         in tokens_used, the account id is the token owner
      *)
      type t =
        { state_hash : State_hash.Stable.V1.t
        ; parent_hash : State_hash.Stable.V1.t
        ; creator : Public_key.Compressed.Stable.V1.t
        ; block_winner : Public_key.Compressed.Stable.V1.t
        ; last_vrf_output : Consensus_vrf.Output.Truncated.Stable.V1.t
        ; snarked_ledger_hash : Frozen_ledger_hash.Stable.V1.t
        ; staking_epoch_data : Mina_base.Epoch_data.Value.Stable.V1.t
        ; next_epoch_data : Mina_base.Epoch_data.Value.Stable.V1.t
        ; min_window_density : Mina_numbers.Length.Stable.V1.t
        ; total_currency : Currency.Amount.Stable.V1.t
        ; sub_window_densities : Mina_numbers.Length.Stable.V1.t list
        ; ledger_hash : Ledger_hash.Stable.V1.t
        ; height : Unsigned_extended.UInt32.Stable.V1.t
        ; global_slot_since_hard_fork :
            Mina_numbers.Global_slot_since_hard_fork.Stable.V1.t
        ; global_slot_since_genesis :
            Mina_numbers.Global_slot_since_genesis.Stable.V1.t
        ; timestamp : Block_time.Stable.V1.t
        ; user_cmds : User_command.Stable.V2.t list
        ; internal_cmds : Internal_command.Stable.V2.t list
        ; zkapp_cmds : Zkapp_command.Stable.V2.t list
        ; protocol_version : Protocol_version.Stable.V2.t
        ; proposed_protocol_version : Protocol_version.Stable.V2.t option
        ; chain_status : Chain_status.Stable.V1.t
        ; accounts_accessed : (int * Account.Stable.V3.t) list
        ; accounts_created :
            (Account_id.Stable.V2.t * Currency.Fee.Stable.V1.t) list
        ; tokens_used :
            (Token_id.Stable.V2.t * Account_id.Stable.V2.t option) list
        }
      [@@deriving yojson, equal]

      let to_latest
          ({ state_hash
           ; parent_hash
           ; creator
           ; block_winner
           ; last_vrf_output
           ; snarked_ledger_hash
           ; staking_epoch_data
           ; next_epoch_data
           ; min_window_density
           ; total_currency
           ; sub_window_densities
           ; ledger_hash
           ; height
           ; global_slot_since_hard_fork
           ; global_slot_since_genesis
           ; timestamp
           ; user_cmds
           ; internal_cmds
           ; zkapp_cmds
           ; protocol_version
           ; proposed_protocol_version
           ; chain_status
           ; accounts_accessed
           ; accounts_created
           ; tokens_used
           } :
            t ) : Latest.t =
        { state_hash
        ; parent_hash
        ; creator
        ; block_winner
        ; last_vrf_output
        ; snarked_ledger_hash
        ; staking_epoch_data
        ; next_epoch_data
        ; min_window_density
        ; total_currency
        ; sub_window_densities
        ; ledger_hash
        ; height
        ; global_slot_since_hard_fork
        ; global_slot_since_genesis
        ; timestamp
        ; user_cmds
        ; internal_cmds =
            List.map internal_cmds ~f:Internal_command.Stable.V2.to_latest
        ; zkapp_cmds
        ; protocol_version
        ; proposed_protocol_version
        ; chain_status
        ; accounts_accessed =
            List.map accounts_accessed
              ~f:(Tuple2.map_snd ~f:Account.Stable.V3.to_latest)
        ; accounts_created
        ; tokens_used
        }
    end
  end]
end
