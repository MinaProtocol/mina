open Core
open Mina_base
open Transaction_snark_scan_state

let depth = 4

let random gen =
  Quickcheck.random_value ~seed:(`Deterministic "transaction_with_witness_hash")
    gen

let ledger_witness accounts =
  Mina_ledger.Ledger.with_ledger ~depth ~f:(fun ledger ->
      List.iter accounts ~f:(fun account ->
          Mina_ledger.Ledger.create_new_account_exn ledger
            (Account.identifier account)
            account ) ;
      Mina_ledger.Sparse_ledger.of_ledger_subset_exn ledger
        (List.map accounts ~f:Account.identifier) )

let transaction_with_witness () =
  let account1, account2 =
    random (Quickcheck.Generator.both Account.gen Account.gen)
  in
  let coinbase =
    Coinbase.create
      ~amount:(Currency.Amount.of_mina_int_exn 720)
      ~receiver:(Account.public_key account1)
      ~fee_transfer:None
      ~fee_remainder:(Currency.Fee.of_nanomina_int_exn 1)
    |> Or_error.ok_exn
  in
  Transaction_with_witness.create
    ~transaction_with_status:
      { data = Mina_transaction.Transaction.Coinbase coinbase
      ; status = Applied
      }
    ~state_hash:(random State_hash.gen, random State_body_hash.gen)
    ~statement:(random Transaction_snark.Statement.gen)
    ~init_stack:Pending_coinbase.Stack.empty
    ~first_pass_ledger_witness:(ledger_witness [ account1 ])
    ~second_pass_ledger_witness:(ledger_witness [ account1; account2 ])
    ~block_global_slot:(Mina_numbers.Global_slot_since_genesis.of_int 42)

(* The staged ledger hash in each block covers these hashes, so changing them
   is a hard fork. *)
let%test_unit "Transaction_with_witness hash is stable" =
  [%test_eq: string]
    Digestif.SHA256.(to_hex (of_raw_string (transaction_with_witness ()).hash))
    "1156ee51ace72ba6cd2b9935b5dcda7da5338acbeb182a8dc5e55f9d75767d41"
