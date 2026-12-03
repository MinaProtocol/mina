open Core_kernel
open Currency
open Mina_base
open Mina_base_test_helpers
open Mina_ledger_test_helpers
open Mina_transaction_logic
open Signature_lib
open Transaction_logic_tests
open Helpers
open Protocol_config_examples

let expect_failure ~error = function
  | Ok _ ->
      failwith "Success where failure was expected."
  | Error e when String.equal error (Error.to_string_hum e) ->
      ()
  | Error e ->
      failwithf "Unexpected error: '%s'." (Error.to_string_hum e) ()

let signed_command ?(valid_until = Global_slot_since_genesis.max_value) ?signer
    ~sender ~receiver ~fee amount =
  let open Mina_transaction.Transaction in
  let open Test_account in
  let signer =
    Option.value_map ~f:Test_account.public_key signer ~default:sender.pk
    |> Public_key.decompress_exn
  in
  let amt = amount in
  let rcv = receiver.pk in
  let fee' = fee in
  let valid = valid_until in
  let payload =
    let open Signed_command_payload in
    Poly.
      { body = Body.Payment { receiver_pk = rcv; amount = amt }
      ; common =
          (let open Signed_command.Payload.Common.Poly in
          { fee = fee'
          ; fee_payer_pk = sender.pk
          ; nonce = sender.nonce
          ; valid_until = valid
          ; memo = Signed_command_memo.dummy
          })
      }
  in
  Command
    (User_command.Signed_command
       Signed_command.Poly.{ payload; signer; signature = Signature.dummy } )

let balance_to_fee b = Balance.to_amount b |> Amount.to_fee

let setup =
  let open Quickcheck.Generator.Let_syntax in
  let%bind global_slot = Global_slot_since_genesis.gen in
  (* Sender must pay at least 1 nanomina of fee and at least 1 nanomina of transfer. *)
  let%bind sender =
    Test_account.gen_constrained_balance () ~min:Balance.(of_nanomina_int_exn 2)
  in
  (* Amount cannot drain whole sender's balance, because we want a non-zero fee. *)
  let max_amount =
    Balance.(sub_amount sender.balance Amount.one)
    |> Option.value_map ~f:Balance.to_amount ~default:Amount.one
  in
  let%bind amount = Amount.gen_incl Amount.one max_amount in
  (* Receiver's balance must be able to pay the fee and also to accept the amount. *)
  let max_recv_balance =
    Balance.(sub_amount max_int amount) |> Option.value ~default:Balance.zero
  in
  let%bind receiver =
    Test_account.gen_constrained_balance () ~max:max_recv_balance
      ~min:Balance.(of_nanomina_int_exn 1)
  in
  (* We don't decide, who pays the fee yet, so both parties must be able to do so. *)
  let max_sender_fee =
    Balance.(sub_amount sender.balance amount)
    |> Option.value_map ~f:balance_to_fee ~default:Fee.one
  in
  let max_recv_fee = balance_to_fee receiver.balance in
  let%map fee = Fee.(gen_incl Fee.one (min max_sender_fee max_recv_fee)) in
  (global_slot, sender, receiver, amount, fee)

let simple_payment () =
  Quickcheck.test ~trials:1000 setup
    ~f:(fun (global_slot, sender, receiver, amount, fee) ->
      let accounts = [ sender; receiver ] in
      let txn = signed_command ~fee ~sender ~receiver amount in
      let txn_state_view = protocol_state in
      let ledger =
        match Ledger_helpers.ledger_of_accounts accounts with
        | Ok l ->
            l
        | Error _ ->
            assert false
      in
      [%test_pred: Transaction_applied.Stable.Latest.t list Or_error.t]
        Or_error.is_ok
        Or_error.(
          Transaction_logic.apply_transactions ~signature_kind
            ~constraint_constants ~global_slot ~txn_state_view ledger [ txn ]
          >>| List.map ~f:Transaction_applied.read_all_proofs_from_disk) )

let simple_payment_signer_different_from_fee_payer () =
  Quickcheck.test ~trials:1000 setup
    ~f:(fun (global_slot, sender, receiver, amount, fee) ->
      let accounts = [ sender; receiver ] in
      let txn = signed_command ~signer:receiver ~fee ~sender ~receiver amount in
      let txn_state_view = protocol_state in
      let ledger =
        match Ledger_helpers.ledger_of_accounts accounts with
        | Ok l ->
            l
        | Error _ ->
            assert false
      in
      expect_failure
        ~error:
          "Cannot pay fees from a public key that did not sign the transaction"
        (Transaction_logic.apply_transactions ~signature_kind
           ~constraint_constants ~global_slot ~txn_state_view ledger [ txn ] ) )

let coinbase_order_of_created_accounts_is_correct ~with_fee_transfer () =
  let amount = Amount.of_mina_int_exn 720 in
  let make_nondeterministic_pk () =
    Private_key.create () |> Public_key.of_private_key_exn
    |> Public_key.compress
  in
  let receiver = make_nondeterministic_pk () in
  let fee_transfer =
    if with_fee_transfer then
      let receiver_pk = make_nondeterministic_pk () in
      let fee = Fee.of_mina_int_exn 10 in
      Some (Coinbase_fee_transfer.create ~receiver_pk ~fee)
    else None
  in
  let coinbase_txn =
    Or_error.ok_exn
    @@ Coinbase.create ~amount ~receiver ~fee_transfer
         ~fee_remainder:Currency.Fee.zero
  in
  let accounts = [] (* All accounts are new *) in
  let ledger =
    match Ledger_helpers.ledger_of_accounts ~depth:(Fixed_depth 2) accounts with
    | Ok l ->
        l
    | Error _ ->
        assert false
  in
  let txn_global_slot = Global_slot_since_genesis.of_int 5 in
  [%test_pred: Transaction_applied.Coinbase_applied.t Or_error.t] Or_error.is_ok
    (Transaction_logic.apply_coinbase ~constraint_constants ~txn_global_slot
       ledger coinbase_txn ) ;
  let int_loc_of_account pk =
    Ledger.location_of_account ledger pk
    |> Option.value_exn |> Mina_ledger.Ledger.Location.to_path_exn
    |> Mina_ledger.Ledger.Addr.to_int
  in
  let coinbase_accounts_referenced =
    Coinbase.accounts_referenced coinbase_txn
  in
  List.iteri coinbase_accounts_referenced ~f:(fun idx pk ->
      let actual_idx = int_loc_of_account pk in
      [%test_eq: int] actual_idx idx )

let new_test_account balance : Test_account.t =
  { pk =
      Private_key.create () |> Public_key.of_private_key_exn
      |> Public_key.compress
  ; nonce = Mina_numbers.Account_nonce.zero
  ; balance = Balance.of_mina_int_exn balance
  ; zkapp = None
  ; token_id = Token_id.default
  }

let ledger_with_stakers ~staking ~not_staking =
  let ledger =
    Or_error.ok_exn (Ledger_helpers.ledger_of_accounts (staking @ not_staking))
  in
  List.iter not_staking ~f:(fun account ->
      let location =
        Ledger.location_of_account ledger (Test_account.account_id account)
        |> Option.value_exn
      in
      let account = Ledger.get ledger location |> Option.value_exn in
      Ledger.set ledger location { account with is_staking = false } ) ;
  ledger

let apply_one ledger txn =
  Transaction_logic.apply_transactions ~signature_kind ~constraint_constants
    ~global_slot:(Global_slot_since_genesis.of_int 120)
    ~txn_state_view:protocol_state ledger [ txn ]
  |> Or_error.ok_exn |> List.hd_exn

let mina n = Amount.Signed.of_unsigned (Amount.of_mina_int_exn n)

let minus_mina n = Amount.Signed.negate (mina n)

let payment_active_stake_increase ~sender_staking ~receiver_staking ~expected ()
    =
  let sender = new_test_account 100 in
  let receiver = new_test_account 50 in
  let staking, not_staking =
    List.partition_map
      [ (sender, sender_staking); (receiver, receiver_staking) ]
      ~f:(fun (account, is_staking) ->
        if is_staking then First account else Second account )
  in
  let ledger = ledger_with_stakers ~staking ~not_staking in
  let applied =
    apply_one ledger
      (signed_command ~sender ~receiver ~fee:(Fee.of_mina_int_exn 1)
         (Amount.of_mina_int_exn 10) )
  in
  [%test_eq: Amount.Signed.t] expected applied.active_stake_increase

let coinbase_active_stake_increase ~receiver_exists () =
  let receiver = new_test_account 50 in
  let ledger =
    if receiver_exists then
      ledger_with_stakers ~staking:[] ~not_staking:[ receiver ]
    else ledger_with_stakers ~staking:[] ~not_staking:[]
  in
  let amount = Amount.of_mina_int_exn 720 in
  let coinbase =
    Or_error.ok_exn
    @@ Coinbase.create ~amount ~receiver:receiver.pk ~fee_transfer:None
         ~fee_remainder:Fee.zero
  in
  let applied = apply_one ledger (Coinbase coinbase) in
  let expected =
    if receiver_exists then Amount.Signed.zero
    else
      Amount.Signed.of_unsigned
        Amount.(
          Option.value_exn
            (amount - of_fee constraint_constants.account_creation_fee))
  in
  [%test_eq: Amount.Signed.t] expected applied.active_stake_increase

let zkapp_active_stake_increase ~amount ~expected_status ~expected () =
  let fee_payer = new_test_account 100 in
  let sender = new_test_account 50 in
  let receiver = new_test_account 1 in
  let accounts = [ fee_payer; sender; receiver ] in
  let ledger =
    ledger_with_stakers ~staking:[ fee_payer; receiver ] ~not_staking:[ sender ]
  in
  let command =
    Zkapp_cmd_builder.zkapp_cmd
      ~noncemap:(Ledger_helpers.noncemap accounts)
      ~fee:(fee_payer.pk, Fee.of_mina_int_exn 1)
      [ ( Zkapp_cmd_builder.Simple_txn.make ~sender ~receiver
            (Amount.of_mina_int_exn amount)
          :> Zkapp_cmd_builder.transaction )
      ]
  in
  let applied =
    apply_one ledger (Command (User_command.Zkapp_command command))
  in
  [%test_eq: bool] expected_status
    (Transaction_status.equal
       (Transaction_applied.transaction_status applied)
       Applied ) ;
  [%test_eq: Amount.Signed.t] expected applied.active_stake_increase
