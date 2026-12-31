(* Tests that the circuit and the transaction logic agree on the state of a
   zkApp command that has failed partway through. They run the circuit on each
   segment of the command without proving it. *)

open Core
open Currency
open Mina_base
open Signature_lib
module U = Transaction_snark_tests.Util
module Ledger = U.Ledger
module Sparse_ledger = U.Sparse_ledger
module Statement = Transaction_snark.Statement.With_sok

let constraint_constants = U.constraint_constants

let signature_kind = U.signature_kind

(* The call depths of each command's account updates, in order. *)
let call_depths =
  [ [ 0; 0; 0; 0; 0 ]
  ; [ 0; 1; 2; 3 ]
  ; [ 0; 1; 2; 0; 1 ]
  ; [ 0; 0; 1; 2; 2; 1; 0 ]
  ]

let account_update ~fails public_key =
  (* An account's balance can't be decreased without its authorization. *)
  let balance_change =
    if fails then Amount.(Signed.negate (Signed.of_unsigned one))
    else Amount.Signed.zero
  in
  Account_update.with_aux
    ~body:
      { Account_update.Body.dummy with
        public_key
      ; balance_change
      ; authorization_kind = None_given
      }
    ~authorization:Control.Poly.None_given

(* A command whose account update at index [failing] fails. *)
let zkapp_command ~(fee_payer : Keypair.t) ~public_key ~failing depths :
    Zkapp_command.t =
  let account_updates =
    List.mapi depths ~f:(fun i depth ->
        (account_update ~fails:(i = failing) public_key, depth) )
    |> Zkapp_command.Call_forest.of_account_updates ~account_update_depth:snd
    |> Zkapp_command.Call_forest.map ~f:fst
    |> Zkapp_command.Call_forest.accumulate_hashes
         ~hash_account_update:
           (Zkapp_command.Digest.Account_update.create ~signature_kind)
  in
  let fee_payer_update =
    Account_update.Fee_payer.make
      ~body:
        { public_key = Public_key.compress fee_payer.public_key
        ; fee = Fee.of_nanomina_int_exn 1_000_000
        ; valid_until = None
        ; nonce = Mina_numbers.Account_nonce.zero
        }
      ~authorization:Signature.dummy
  in
  let memo = Signed_command_memo.empty in
  let command : Zkapp_command.t =
    { fee_payer = fee_payer_update; account_updates; memo }
  in
  let full_commitment =
    Zkapp_command.Transaction_commitment.create_complete
      (Zkapp_command.commitment command)
      ~memo_hash:(Signed_command_memo.hash memo)
      ~fee_payer_hash:
        (Zkapp_command.Digest.Account_update.create ~signature_kind
           (Account_update.of_fee_payer fee_payer_update) )
  in
  let authorization =
    Schnorr.Chunked.sign ~signature_kind fee_payer.private_key
      (Random_oracle.Input.Chunked.field full_commitment)
  in
  { command with fee_payer = { fee_payer_update with authorization } }

let segments ledger command =
  let state_body = U.genesis_state_body in
  let state_view = U.genesis_state_view in
  let global_slot =
    Mina_numbers.Global_slot_since_genesis.succ
      state_view.global_slot_since_genesis
  in
  let first_pass_ledger =
    Sparse_ledger.of_ledger_subset_exn ledger
      (Zkapp_command.accounts_referenced command)
  in
  let ledger_after_coinbase = Ledger.merkle_root ledger in
  let (_ : Ledger.Transaction_partially_applied.t) =
    Ledger.apply_transaction_first_pass ~signature_kind ~constraint_constants
      ~global_slot ~txn_state_view:state_view ledger
      (Mina_transaction.Transaction.Command (Zkapp_command command))
    |> Or_error.ok_exn
  in
  Transaction_snark.zkapp_command_witnesses_exn ~signature_kind
    ~constraint_constants ~global_slot ~state_body
    ~fee_excess:Amount.Signed.zero ~total_currency:state_view.total_currency
    ~ledger_after_coinbase ~total_supply_after_coinbase:Amount.zero
    ~blockchain_snarked_up_to_height:
      (Mina_state.Protocol_state.Body.blockchain_length state_body)
    [ ( `Pending_coinbase_init_stack U.init_stack
      , `Pending_coinbase_of_statement
          (U.pending_coinbase_state_stack
             ~state_body_hash:U.genesis_state_body_hash ~global_slot )
      , `Sparse_ledger first_pass_ledger
      , `Ledger ledger
      , `Connecting_ledger_hash (Ledger.merkle_root ledger)
      , command )
    ]

(* Call [f] on the segments of each command, with a failure at each of its
   account updates in turn. *)
let iter_commands ~f =
  let fee_payer = Keypair.create () in
  let public_key = Public_key.compress (Keypair.create ()).public_key in
  List.iter call_depths ~f:(fun depths ->
      List.iteri depths ~f:(fun failing _ ->
          Ledger.with_ledger ~depth:U.ledger_depth ~f:(fun ledger ->
              List.iter
                [ Public_key.compress fee_payer.public_key; public_key ]
                ~f:(fun pk ->
                  let id = Account_id.create pk Token_id.default in
                  Ledger.create_new_account_exn ledger id
                    (Account.create id
                       (Balance.of_nanomina_int_exn 1_000_000_000) ) ) ;
              f
                (segments ledger
                   (zkapp_command ~fee_payer ~public_key ~failing depths) ) ) ) )

let check (witness, spec, statement) =
  Transaction_snark.For_tests.check_zkapp_command_segment ~signature_kind
    ~constraint_constants ~statement ~witness ~spec

let ends_failed (_, _, (statement : Statement.t)) =
  not statement.target.local_state.success

let with_stack_frame stack_frame (statement : Statement.t) : Statement.t =
  { statement with
    target =
      { statement.target with
        local_state = { statement.target.local_state with stack_frame }
      }
  }

let suite () =
  Transaction_snark_test_suite.make ~name:"zkapp_failure"
  @@ fun ~test ->
  test "failing commands match the transaction logic" (fun () ->
      iter_commands ~f:(List.iter ~f:(fun s -> Or_error.ok_exn (check s))) ) ;
  test "a failed segment can't end with another stack frame" (fun () ->
      let checked = ref 0 in
      iter_commands ~f:(fun segments ->
          List.filter segments ~f:ends_failed
          |> List.iter ~f:(fun (witness, spec, statement) ->
                 incr checked ;
                 let statement =
                   with_stack_frame
                     (Stack_frame.Digest.create Stack_frame.empty)
                     statement
                 in
                 assert (Or_error.is_error (check (witness, spec, statement))) ) ) ;
      assert (!checked > 0) )
