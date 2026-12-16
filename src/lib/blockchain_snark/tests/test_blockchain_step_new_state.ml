(* Each field of the protocol state that the blockchain step produces is either
   determined by the step, so that a witness recording any other value is
   rejected, or a free input of the block producer. These tests take the
   branch in which a ledger proof is emitted, from the state before genesis, and
   check both: the recorded state against the step's own inputs, and the
   verified ledger proof statement against the previous one.

   They run [Blockchain_snark.check] at [Proof_level.No_check], so dummy proofs
   suffice. *)

open Core_kernel
module Blockchain_snark = Blockchain_snark.Blockchain_snark_state
module Blockchain_state = Mina_state.Blockchain_state
module Registers = Mina_state.Registers

module Local_state = Mina_transaction_logic.Zkapp_command_logic.Local_state

module G = (val Genesis_constants.profiled ())

let constraint_constants = G.constraint_constants

let consensus_constants =
  Consensus.Constants.create ~constraint_constants
    ~protocol_constants:G.genesis_constants.protocol

let genesis_ledger =
  Consensus.Genesis_data.Ledger.to_hashed Genesis_ledger.for_unit_tests

let genesis_epoch_data =
  Consensus.Genesis_data.Epoch.to_hashed
    Consensus.Genesis_data.Epoch.for_unit_tests

let genesis_body_reference = Staged_ledger_diff.genesis_body_reference

let genesis_epoch_ledger = Genesis_ledger.Packed.t Genesis_ledger.for_unit_tests

let negative_one_state =
  Mina_state.Protocol_state.negative_one ~genesis_ledger ~genesis_epoch_data
    ~constraint_constants ~fork:None ~consensus_constants
    ~genesis_body_reference

let genesis_protocol_state =
  (Mina_state.Genesis_protocol_state.t ~genesis_ledger ~genesis_epoch_data
     ~constraint_constants ~fork:None ~consensus_constants
     ~genesis_body_reference )
    .data

let previous_ledger_proof_statement =
  negative_one_state |> Mina_state.Protocol_state.blockchain_state
  |> Blockchain_state.ledger_proof_statement

let consensus_handler =
  Consensus.Data.Prover_state.precomputed_handler ~constraint_constants
    ~genesis_epoch_ledger

let hash_of_int n =
  Snark_params.Tick.Field.of_int n |> Mina_base.Frozen_ledger_hash.of_hash

let other_hash = hash_of_int 999999

let verified_statement : Transaction_snark.Statement.With_sok.t =
  let advanced_hash = hash_of_int 111111 in
  { previous_ledger_proof_statement with
    target =
      { previous_ledger_proof_statement.target with
        first_pass_ledger = advanced_hash
      ; second_pass_ledger = advanced_hash
      }
  ; sok_digest = Mina_base.Sok_message.Digest.default
  }

let recorded (s : Transaction_snark.Statement.With_sok.t) :
    Mina_state.Snarked_ledger_state.t =
  { s with sok_digest = () }

let honest_blockchain_state =
  { (Mina_state.Protocol_state.blockchain_state genesis_protocol_state) with
    ledger_proof_statement = recorded verified_statement
  }

let check ?(txn_snark = verified_statement) blockchain_state =
  let transition =
    Mina_state.Snark_transition.create_value ~blockchain_state
      ~consensus_transition:Consensus.Data.Consensus_transition.genesis
      ~pending_coinbase_update:Mina_base.Pending_coinbase.Update.genesis ()
  in
  let new_state =
    Mina_state.Protocol_state.create_value
      ~previous_state_hash:
        (Mina_state.Protocol_state.previous_state_hash genesis_protocol_state)
      ~genesis_state_hash:
        (Mina_state.Protocol_state.hashes negative_one_state).state_hash
      ~blockchain_state
      ~consensus_state:
        (Mina_state.Protocol_state.consensus_state genesis_protocol_state)
      ~constants:(Mina_state.Protocol_state.constants genesis_protocol_state)
  in
  Blockchain_snark.check
    { prev_state = negative_one_state
    ; prev_state_proof = Lazy.force Mina_base.Proof.blockchain_dummy
    ; transition
    ; txn_snark
    ; txn_snark_proof = Lazy.force Mina_base.Proof.transaction_dummy
    }
    ~handler:consensus_handler
    ~proof_level:Genesis_constants.Proof_level.No_check ~constraint_constants
    new_state

let perturbed_registers (r : Registers.Value.t) =
  let set field v = (Field.name field, Field.fset field r v) in
  let ledger acc field = set field other_hash :: acc in
  let amount acc field =
    set field
      (Option.value_exn
         Currency.Amount.(Field.get field r + of_nanomina_int_exn 1) )
    :: acc
  in
  Registers.Fields.fold ~init:[] ~first_pass_ledger:ledger
    ~second_pass_ledger:ledger
    ~pending_coinbase_stack:(fun acc field ->
      set field
        (Mina_base.Pending_coinbase.Stack.push_state
           Mina_base.State_body_hash.dummy
           Mina_numbers.Global_slot_since_genesis.zero r.pending_coinbase_stack )
      :: acc )
    ~local_state:(fun acc field ->
      set field
        { r.local_state with
          Local_state.account_update_index =
            Mina_numbers.Index.succ r.local_state.account_update_index
        }
      :: acc )
    ~fee_excess:(fun acc field ->
      set field
        (Currency.Fee.Signed.create
           ~magnitude:(Currency.Fee.of_nanomina_int_exn 1_000)
           ~sgn:Sgn.Pos )
      :: acc )
    ~total_currency:amount ~ledger_after_coinbase:ledger
    ~total_supply_after_coinbase:amount
    ~blockchain_snarked_up_to_height:(fun acc field ->
      set field (Mina_numbers.Length.succ (Field.get field r)) :: acc )

let perturbed_statements (s : Transaction_snark.Statement.With_sok.t) =
  List.map (perturbed_registers s.source) ~f:(fun (name, source) ->
      ("source." ^ name, { s with source }) )
  @ List.map (perturbed_registers s.target) ~f:(fun (name, target) ->
        ("target." ^ name, { s with target }) )
  @ [ ("connecting_ledger_left", { s with connecting_ledger_left = other_hash })
    ; ( "connecting_ledger_right"
      , { s with connecting_ledger_right = other_hash } )
    ]

(* Every field of the blockchain state, each with the perturbations of it that
   the step must reject and those it must accept. *)
let blockchain_state_perturbations =
  let bs = honest_blockchain_state in
  let with_ ?(accept = []) ~reject _field =
    List.map reject ~f:(fun (name, bs) -> (name, bs, `Reject))
    @ List.map accept ~f:(fun (name, bs) -> (name, bs, `Accept))
  in
  let staged_ledger_hash ~pending_coinbase_depth =
    let module H = Mina_base.Staged_ledger_hash in
    H.of_aux_ledger_and_coinbase_hash
      (H.Aux_hash.of_sha256 (Digestif.SHA256.digest_string "another"))
      (H.ledger_hash bs.staged_ledger_hash)
      ( Mina_base.Pending_coinbase.create ~depth:pending_coinbase_depth
          ~ring_size:
            (Genesis_constants.Constraint_constants.pending_coinbase_ring_size
               constraint_constants )
          ()
      |> Or_error.ok_exn )
  in
  Blockchain_state.Poly.Stable.Latest.Fields.to_list
    ~staged_ledger_hash:
      (with_
         ~reject:
           [ ( "staged_ledger_hash with another pending coinbase"
             , { bs with
                 staged_ledger_hash =
                   staged_ledger_hash
                     ~pending_coinbase_depth:
                       (constraint_constants.pending_coinbase_depth + 1)
               } )
           ; ( "staged_ledger_hash with another ledger hash, without a coinbase"
             , { bs with
                 staged_ledger_hash =
                   Mina_base.Staged_ledger_hash.with_ledger_hash
                     bs.staged_ledger_hash
                     (Mina_base.Frozen_ledger_hash.to_ledger_hash other_hash)
               } )
           ]
         ~accept:
           [ ( "staged_ledger_hash with another aux hash"
             , { bs with
                 staged_ledger_hash =
                   staged_ledger_hash
                     ~pending_coinbase_depth:
                       constraint_constants.pending_coinbase_depth
               } )
           ] )
    ~staged_total_supply:
      (with_
         ~reject:
           [ ( "staged_total_supply, without a coinbase"
             , { bs with
                 staged_total_supply =
                   Currency.Amount.(
                     bs.staged_total_supply + of_nanomina_int_exn 1)
                   |> Option.value_exn
               } )
           ] )
    ~pending_coinbase_stack_index:
      (with_
         ~reject:
           [ ( "pending_coinbase_stack_index skipping a slot"
             , { bs with
                 pending_coinbase_stack_index =
                   Mina_numbers.Index.(
                     succ (succ bs.pending_coinbase_stack_index))
               } )
           ] )
    ~genesis_ledger_hash:
      (with_
         ~reject:
           [ ( "genesis_ledger_hash"
             , { bs with genesis_ledger_hash = other_hash } )
           ] )
    ~ledger_proof_statement:
      (with_
         ~reject:
           (List.map (perturbed_statements verified_statement)
              ~f:(fun (name, s) ->
                ( "ledger_proof_statement." ^ name
                , { bs with ledger_proof_statement = recorded s } ) ) ) )
    ~timestamp:
      (with_ ~reject:[]
         ~accept:
           [ ( "timestamp"
             , { bs with
                 timestamp =
                   Block_time.add bs.timestamp (Block_time.Span.of_ms 1L)
               } )
           ] )
    ~body_reference:
      (with_ ~reject:[]
         ~accept:
           [ ( "body_reference"
             , { bs with
                 body_reference = Blake2.digest_string "another body reference"
               } )
           ] )
  |> List.concat

let expect name expected result =
  match (expected, result) with
  | `Accept, Ok () | `Reject, Error _ ->
      ()
  | `Accept, Error e ->
      Alcotest.failf "%s was rejected: %s" name (Error.to_string_hum e)
  | `Reject, Ok () ->
      Alcotest.failf "%s was accepted" name

let test_honest_accepted () =
  expect "the honest state" `Accept (check honest_blockchain_state)

let test_recorded_state () =
  List.iter blockchain_state_perturbations ~f:(fun (name, bs, expected) ->
      expect name expected (check bs) )

(* A statement that does not continue from the previous one, recorded as the
   state the step verified it into. *)
let test_disconnected_statement () =
  List.iter (perturbed_statements verified_statement) ~f:(fun (name, s) ->
      if
        String.is_prefix name ~prefix:"source."
        || String.equal name "connecting_ledger_left"
      then
        expect name `Reject
          (check ~txn_snark:s
             { honest_blockchain_state with
               ledger_proof_statement = recorded s
             } ) )

let tests =
  [ ( "proof emitted"
    , [ Alcotest.test_case "honest state accepted" `Quick test_honest_accepted
      ; Alcotest.test_case "recorded state follows from the step" `Quick
          test_recorded_state
      ; Alcotest.test_case "verified statement continues the previous one"
          `Quick test_disconnected_statement
      ] )
  ]

let () =
  match Node_config.profile with
  | "dev" ->
      Alcotest.run "Blockchain step new state" tests
  | other ->
      Printf.printf "Skipping under profile %s (dev-only fixtures)\n%!" other
