(* Drives a staged ledger through a chain of blocks, building each protocol
   state as the block producer does, and runs the blockchain step on every
   block at [Proof_level.Check]. Where a block emits a ledger proof, statements
   that do not continue from the previous proof are also offered to the step,
   and must be rejected. *)

open Core
open Async
open Mina_base
module Ledger = Mina_ledger.Ledger
module Sl = Staged_ledger
module Protocol_state = Mina_state.Protocol_state
module Blockchain_state = Mina_state.Blockchain_state

let constraint_constants =
  Genesis_constants.For_unit_tests.Constraint_constants.t

let genesis_constants = Genesis_constants.For_unit_tests.t

let logger = Logger.null ()

let signature_kind = Mina_signature_kind.Testnet

let consensus_constants =
  Consensus.Constants.create ~constraint_constants
    ~protocol_constants:genesis_constants.protocol

let packed = Genesis_ledger.for_unit_tests

let genesis_ledger = Lazy.force (Genesis_ledger.Packed.t packed)

let producer_sk, producer_account =
  let sk, account = Genesis_ledger.Packed.largest_account_exn packed in
  (Option.value_exn sk, account)

let producer_keypair = Signature_lib.Keypair.of_private_key_exn producer_sk

let producer_pk = Signature_lib.Public_key.compress producer_keypair.public_key

let genesis_state, _ = Sl.Test_helpers.dummy_state_and_view ()

let winning_slot_after after =
  let module Context = struct
    let logger = logger

    let constraint_constants = constraint_constants

    let consensus_constants = consensus_constants
  end in
  let staking =
    Consensus.Data.Consensus_state.staking_epoch_data
      (Protocol_state.consensus_state genesis_state)
  in
  let producer_index =
    Ledger.location_of_account genesis_ledger
      (Account_id.create producer_pk Token_id.default)
    |> Option.value_exn |> Ledger.Location.to_path_exn |> Ledger.Addr.to_int
  in
  let delegators =
    Account.Index.Table.of_alist_exn [ (producer_index, producer_account) ]
  in
  let rec go slot =
    if slot >= Unsigned.UInt32.to_int consensus_constants.slots_per_epoch then
      failwith "no winning slot in the first epoch"
    else
      let global_slot = Mina_numbers.Global_slot_since_hard_fork.of_int slot in
      match%bind
        Interruptible.force
          (Consensus.Data.Vrf.check
             ~context:(module Context)
             ~should_stop:(fun () -> false)
             ~global_slot ~seed:staking.seed ~producer_private_key:producer_sk
             ~producer_public_key:producer_pk
             ~total_stake:staking.ledger.total_currency
             ~get_delegators:(fun pk ->
               Option.some_if
                 (Signature_lib.Public_key.Compressed.equal pk producer_pk)
                 delegators ) )
      with
      | Ok (Some (`Vrf_eval _, `Vrf_output vrf_result, `Delegator delegator)) ->
          return
            ( slot
            , { Consensus.Data.Slot_won.delegator
              ; producer = producer_keypair
              ; global_slot
              ; global_slot_since_genesis =
                  Mina_numbers.Global_slot_since_genesis.of_int slot
              ; vrf_result
              } )
      | Ok None ->
          go (slot + 1)
      | Error () ->
          failwith "VRF check interrupted"
  in
  go (after + 1)

let funded_accounts =
  Lazy.force (Genesis_ledger.Packed.accounts packed)
  |> List.filter_map ~f:(fun (sk, (a : Account.t)) ->
         Option.bind sk ~f:(fun sk ->
             Option.some_if
               ( Currency.Balance.(a.balance >= of_mina_int_exn 1_000)
               && Account.Timing.equal a.timing Untimed )
               ( Signature_lib.Keypair.of_private_key_exn sk
               , Currency.Balance.to_amount a.balance
               , a.nonce
               , a.timing ) ) )

(* The zkApps come from an account of their own, so that their nonces don't
   interleave with the payments'. *)
let zkapp_sender, payment_senders =
  match funded_accounts with
  | payment_sender :: (zkapp_sender, _, _, _) :: _ ->
      (zkapp_sender, [ payment_sender ])
  | _ ->
      failwith "no funded accounts to send payments and zkApps from"

let commands ~length =
  let init_state : Ledger.init_state = Array.of_list payment_senders in
  Quickcheck.random_value ~seed:(`Deterministic "blockchain step")
    (User_command.Valid.Gen.sequence ~length ~sign_type:(`Real signature_kind)
       init_state )

(* Signed zkApp transfers from [zkapp_sender], each to a new account, taking
   the nonces that follow the one [staged_ledger] has for it. *)
let zkapp_commands ~staged_ledger ~count =
  let sender_pk = Signature_lib.Public_key.compress zkapp_sender.public_key in
  let nonce =
    let ledger = Sl.ledger staged_ledger in
    Ledger.location_of_account ledger
      (Account_id.create sender_pk Token_id.default)
    |> Option.bind ~f:(Ledger.get ledger)
    |> Option.value_exn
    |> fun (a : Account.t) -> a.nonce
  in
  let received = Currency.Amount.of_mina_int_exn 1 in
  let amount =
    Currency.Amount.(
      add received (of_fee constraint_constants.account_creation_fee))
    |> Option.value_exn
  in
  List.init count ~f:(fun i ->
      let nonce = Account.Nonce.add nonce (Account.Nonce.of_int i) in
      let receiver =
        Quickcheck.random_value
          ~seed:(`Deterministic ("receiver " ^ Account.Nonce.to_string nonce))
          Signature_lib.Public_key.Compressed.gen
      in
      let zkapp_command =
        Transaction_snark.For_tests.multiple_transfers ~constraint_constants
          { fee = Currency.Fee.of_mina_int_exn 1
          ; sender = (zkapp_sender, nonce)
          ; fee_payer = None
          ; receivers = [ (receiver, received) ]
          ; amount
          ; zkapp_account_keypairs = []
          ; memo = Signed_command_memo.empty
          ; new_zkapp_account = false
          ; snapp_update = Account_update.Update.dummy
          ; call_data = Snark_params.Tick.Field.zero
          ; events = []
          ; actions = []
          ; preconditions = None
          }
      in
      User_command.Zkapp_command
        (Or_error.ok_exn
           (Zkapp_command.Valid.For_tests.to_valid ~failed:false
              ~find_vk:(fun _ _ -> failwith "no zkApp here is proved")
              zkapp_command ) ) )

let has_zkapp (commands : User_command.t With_status.t list) =
  List.exists commands ~f:(fun { With_status.data; _ } ->
      match data with Zkapp_command _ -> true | Signed_command _ -> false )

let free_work (stmts : Transaction_snark_work.Statement.t) =
  let fee = Currency.Fee.zero in
  let sok_digest =
    Sok_message.digest (Sok_message.create ~fee ~prover:producer_pk)
  in
  Some
    (Transaction_snark_work.Checked.create_unsafe
       { fee
       ; proofs =
           One_or_two.map stmts ~f:(fun statement ->
               Ledger_proof.Cached.create ~statement ~sok_digest
                 ~proof:(Lazy.force Proof.For_tests.transaction_dummy_tag) )
       ; prover = producer_pk
       } )

let verifier =
  Thread_safe.block_on_async_exn (fun () ->
      Verifier.For_tests.default ~constraint_constants ~logger
        ~proof_level:Genesis_constants.For_unit_tests.Proof_level.t () )

(* The protocol state a producer would build on [prev_state] after applying a
   block that leaves [staged_ledger] and verifies [txn_snark], if any. *)
let produce ?staged_ledger_hash ~prev_state ~staged_ledger ~staged_total_supply
    ~slot_won ~supercharge_coinbase ~pending_coinbase_update
    ~(txn_snark : Transaction_snark.Statement.With_sok.t option) =
  let prev_blockchain_state = Protocol_state.blockchain_state prev_state in
  let genesis_ledger_hash =
    Blockchain_state.genesis_ledger_hash prev_blockchain_state
  in
  let ledger_proof_opt =
    Option.map txn_snark ~f:(fun s ->
        Ledger_proof.For_tests.Cached.mk_dummy_proof
          ~statement:{ s with sok_digest = () } ~fee:Currency.Fee.zero
          ~prover:producer_pk )
  in
  let ledger_proof_statement =
    Block_producer.next_ledger_proof_statement
      ~previous_protocol_state:prev_state ledger_proof_opt
  in
  let total_currency =
    Block_producer.total_currency_of_ledger_proof
      ~previous_protocol_state:prev_state ledger_proof_opt
  in
  let blockchain_state =
    Blockchain_state.create_value
      ~staged_ledger_hash:
        (Option.value staged_ledger_hash ~default:(Sl.hash staged_ledger))
      ~staged_total_supply
      ~pending_coinbase_stack_index:
        (Pending_coinbase.current_index
           (Sl.pending_coinbase_collection staged_ledger) )
      ~genesis_ledger_hash
      ~timestamp:(Blockchain_state.timestamp prev_blockchain_state)
      ~body_reference:(Blockchain_state.body_reference prev_blockchain_state)
      ~ledger_proof_statement
  in
  let block_data =
    Consensus.Hooks.get_block_data ~slot_won
      ~ledger_snapshot:
        (Consensus.Data.Local_state.Snapshot.Ledger_snapshot
         .Genesis_epoch_ledger
           packed )
      ~coinbase_receiver:`Producer
  in
  let next_state, consensus_transition =
    Mina_state.Consensus_state_hooks.generate_transition
      ~previous_protocol_state:prev_state ~blockchain_state
      ~current_time:
        ( Time.now () |> Time.to_span_since_epoch |> Time.Span.to_ms
        |> Int64.of_float )
      ~block_data ~supercharge_coinbase
      ~snarked_ledger_hash:
        (Blockchain_state.snarked_ledger_hash prev_blockchain_state)
      ~genesis_ledger_hash ~total_currency ~logger ~constraint_constants
  in
  let transition =
    Mina_state.Snark_transition.create_value ~blockchain_state
      ~consensus_transition ~pending_coinbase_update ()
  in
  let txn_snark =
    Option.value txn_snark
      ~default:
        { (Blockchain_state.ledger_proof_statement
             (Protocol_state.blockchain_state next_state) )
          with
          sok_digest = Sok_message.Digest.default
        }
  in
  (next_state, transition, txn_snark, block_data)

let check_step ~prev_state ~prev_staged_ledger
    (next_state, transition, txn_snark, block_data) =
  Blockchain_snark.Blockchain_snark_state.check
    { prev_state
    ; prev_state_proof = Lazy.force Proof.blockchain_dummy
    ; transition
    ; txn_snark
    ; txn_snark_proof = Lazy.force Proof.transaction_dummy
    }
    ~handler:
      (Consensus.Data.Prover_state.handler
         (Consensus.Data.Block_data.prover_state block_data)
         ~constraint_constants
         ~pending_coinbase:
           { Pending_coinbase_witness.pending_coinbases =
               Sl.pending_coinbase_collection prev_staged_ledger
           } )
    ~proof_level:Genesis_constants.Proof_level.Check ~constraint_constants
    next_state

let check_protocol_state ~prev_state ~staged_ledger ~staged_total_supply
    ~(txn_snark : Transaction_snark.Statement.With_sok.t option)
    (next_state, _, _, _) =
  Mina_block.Validation.check_protocol_state ~logger ~constraint_constants
    ~parent_protocol_state:prev_state
    ~parent_state_hash:(Protocol_state.hashes prev_state).state_hash
    ~ledger_proof_statement:
      (Option.map txn_snark ~f:(fun s -> { s with sok_digest = () }))
    ~staged_ledger_hash:(Sl.hash staged_ledger) ~staged_total_supply
    ~pending_coinbase_stack_index:
      (Pending_coinbase.current_index
         (Sl.pending_coinbase_collection staged_ledger) )
    ~body_reference:
      (Blockchain_state.body_reference
         (Protocol_state.blockchain_state next_state) )
    next_state

let disconnected_statements (s : Transaction_snark.Statement.With_sok.t) =
  let one = Currency.Amount.of_nanomina_int_exn 1 in
  let add a = Option.value_exn (Currency.Amount.add a one) in
  let other_hash = Quickcheck.random_value Frozen_ledger_hash.gen in
  [ ( "source.total_currency"
    , { s with
        source = { s.source with total_currency = add s.source.total_currency }
      ; target =
          { s.target with
            total_currency = add s.target.total_currency
          ; total_supply_after_coinbase =
              add s.target.total_supply_after_coinbase
          }
      } )
  ; ( "source.ledger_after_coinbase"
    , { s with source = { s.source with ledger_after_coinbase = other_hash } }
    )
  ; ( "source and target ledger_after_coinbase"
    , { s with
        source = { s.source with ledger_after_coinbase = other_hash }
      ; target = { s.target with ledger_after_coinbase = other_hash }
      } )
  ; ( "source.fee_excess"
    , { s with
        source =
          { s.source with
            fee_excess =
              Currency.Fee.Signed.of_unsigned
                (Currency.Fee.of_nanomina_int_exn 1)
          }
      } )
  ; ( "source.total_supply_after_coinbase"
    , { s with
        source =
          { s.source with
            total_supply_after_coinbase =
              add s.source.total_supply_after_coinbase
          }
      } )
  ; ( "source.first_pass_ledger"
    , { s with source = { s.source with first_pass_ledger = other_hash } } )
  ]

let proofs_to_check = 8

(* What each block of the chain carries: blocks without transactions, at the
   start and later on, and runs of zkApp blocks of varying sizes, which fall
   across the boundaries between trees. *)
let block_contents ~transaction_capacity i =
  if i = 0 || i = 4 then `Empty
  else if i >= 6 && i < 6 + (2 * transaction_capacity) then
    `Zkapps (1 + (i mod transaction_capacity))
  else `Payments

let test_chain () =
  let transaction_capacity =
    Int.pow 2 constraint_constants.transaction_capacity_log_2
  in
  let max_blocks = 60 in
  let cmds = commands ~length:(transaction_capacity * max_blocks) in
  Thread_safe.block_on_async_exn (fun () ->
      let rec go ~blocks ~proofs ~zkapps_split ~supplies_differ
          ~payments_included ~slot ~prev_state ~staged_ledger cmds =
        if proofs >= proofs_to_check then (
          if not zkapps_split then
            failwith "no block put zkApps on both sides of a tree boundary" ;
          if not supplies_differ then
            failwith "no proof ended after an account creation mid-block" ;
          if not payments_included then failwith "no block included a payment" ;
          return () )
        else if blocks >= max_blocks then
          failwithf "only %d ledger proofs emitted in %d blocks" proofs blocks
            ()
        else
          let%bind slot, slot_won = winning_slot_after slot in
          let global_slot =
            Mina_numbers.Global_slot_since_genesis.of_int slot
          in
          let current_state_view =
            Protocol_state.Body.view (Protocol_state.body prev_state)
          in
          let supercharge_coinbase =
            not (Account.has_locked_tokens ~global_slot producer_account)
          in
          let create_diff transactions =
            match
              Sl.create_diff ~constraint_constants ~global_slot staged_ledger
                ~logger ~current_state_view
                ~transactions_by_fee:(Sequence.of_list transactions)
                ~get_completed_work:free_work ~supercharge_coinbase
                ~coinbase_receiver:producer_pk ~zkapp_cmd_limit:None
            with
            | Ok (diff, _) ->
                Staged_ledger_diff.forget diff
            | Error e ->
                Error.raise (Sl.Pre_diff_info.Error.to_error e)
          in
          let diff, payments_used =
            match block_contents ~transaction_capacity blocks with
            | `Empty ->
                (Staged_ledger_diff.empty_diff, 0)
            | `Zkapps count ->
                (create_diff (zkapp_commands ~staged_ledger ~count), 0)
            | `Payments ->
                let diff = create_diff (List.take cmds transaction_capacity) in
                (diff, List.length (Staged_ledger_diff.commands diff))
          in
          let zkapps_split =
            zkapps_split
            ||
            let { Sl.Scan_state.Tree_metrics.available_space; _ } =
              List.last_exn
                (Sl.Scan_state.tree_metrics (Sl.scan_state staged_ledger))
            in
            let current_tree, next_tree =
              List.split_n (Staged_ledger_diff.commands diff) available_space
            in
            has_zkapp current_tree && has_zkapp next_tree
          in
          let hashes = Protocol_state.hashes prev_state in
          let%bind ( proof
                   , next_staged_ledger
                   , pending_coinbase_update
                   , staged_total_supply ) =
            match%map
              Sl.apply ~skip_verification:`All ~constraint_constants
                ~global_slot staged_ledger diff ~logger ~verifier
                ~get_completed_work:(Fn.const None) ~current_state_view
                ~state_and_body_hash:
                  (hashes.state_hash, Option.value_exn hashes.state_body_hash)
                ~coinbase_receiver:producer_pk ~supercharge_coinbase
                ~zkapp_cmd_limit_hardcap:200 ~signature_kind
                ~snarked_up_to_height:
                  (Blockchain_state.blockchain_snarked_up_to_height
                     (Protocol_state.blockchain_state prev_state) )
            with
            | Error e ->
                Error.raise (Sl.Staged_ledger_error.to_error e)
            | Ok
                ( `Ledger_proof proof
                , `Staged_ledger next_staged_ledger
                , `Accounts_created _
                , `Pending_coinbase_update (_, pending_coinbase_update)
                , `Staged_total_supply staged_total_supply ) ->
                ( proof
                , next_staged_ledger
                , pending_coinbase_update
                , staged_total_supply )
          in
          let txn_snark =
            Option.map proof ~f:(fun proof ->
                Ledger_proof.statement_with_sok
                  (Ledger_proof.Cached.read_proof_from_disk proof) )
          in
          let produce ?staged_ledger_hash
              ?(staged_total_supply = staged_total_supply) txn_snark =
            produce ?staged_ledger_hash ~prev_state
              ~staged_ledger:next_staged_ledger ~staged_total_supply ~slot_won
              ~supercharge_coinbase ~pending_coinbase_update ~txn_snark
          in
          let honest = produce txn_snark in
          ( match
              check_step ~prev_state ~prev_staged_ledger:staged_ledger honest
            with
          | Ok () ->
              ()
          | Error e ->
              failwithf "the block at slot %d was rejected: %s" slot
                (Error.to_string_hum e) () ) ;
          ( match
              check_protocol_state ~prev_state ~staged_ledger:next_staged_ledger
                ~staged_total_supply ~txn_snark honest
            with
          | Ok () ->
              ()
          | Error e ->
              failwithf "validation rejected the block at slot %d: %s" slot
                (Error.to_string_hum e) () ) ;
          Option.iter txn_snark ~f:(fun s ->
              List.iter (disconnected_statements s) ~f:(fun (name, s) ->
                  match
                    check_step ~prev_state ~prev_staged_ledger:staged_ledger
                      (produce (Some s))
                  with
                  | Ok () ->
                      failwithf
                        "a proof perturbed in %s was accepted at slot %d" name
                        slot ()
                  | Error _ ->
                      () ) ) ;
          ( match pending_coinbase_update.action with
          | Update_none ->
              let other_supply =
                Option.value_exn
                  (Currency.Amount.add staged_total_supply
                     (Currency.Amount.of_nanomina_int_exn 1) )
              in
              let other_ledger_hash =
                Staged_ledger_hash.with_ledger_hash
                  (Sl.hash next_staged_ledger)
                  (Quickcheck.random_value Ledger_hash.gen)
              in
              List.iter
                [ ( "staged_total_supply"
                  , produce ~staged_total_supply:other_supply txn_snark )
                ; ( "the staged ledger hash"
                  , produce ~staged_ledger_hash:other_ledger_hash txn_snark )
                ]
                ~f:(fun (name, block) ->
                  match
                    check_step ~prev_state ~prev_staged_ledger:staged_ledger
                      block
                  with
                  | Ok () ->
                      failwithf
                        "a block without a coinbase changing %s was accepted \
                         at slot %d"
                        name slot ()
                  | Error _ ->
                      () )
          | Update_one | Update_two_coinbase_in_second ->
              () ) ;
          let next_state, _, _, _ = honest in
          go ~blocks:(blocks + 1)
            ~proofs:(proofs + Bool.to_int (Option.is_some proof))
            ~zkapps_split
            ~supplies_differ:
              ( supplies_differ
              || Option.exists txn_snark ~f:(fun { target; _ } ->
                     not
                       (Currency.Amount.equal target.total_currency
                          target.total_supply_after_coinbase ) ) )
            ~payments_included:(payments_included || payments_used > 0)
            ~slot ~prev_state:next_state ~staged_ledger:next_staged_ledger
            (List.drop cmds payments_used)
      in
      go ~blocks:0 ~proofs:0 ~zkapps_split:false ~supplies_differ:false
        ~payments_included:false ~slot:0 ~prev_state:genesis_state
        ~staged_ledger:
          (Sl.create_exn ~constraint_constants
             ~ledger:(Ledger.copy genesis_ledger) )
        cmds )

let%test_unit "every block is accepted and every emitted proof must continue \
               the previous one" =
  test_chain ()
