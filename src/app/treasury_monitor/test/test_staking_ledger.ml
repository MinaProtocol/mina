(* test_staking_ledger.ml -- the root and the voting weights *)

open Core
open Signature_lib
open Mina_base
open Treasury_monitor_lib
module Field = Snark_params.Tick.Field

let keys =
  Quickcheck.random_value ~seed:(`Deterministic "treasury monitor")
    (Quickcheck.Generator.list_with_length 8 Public_key.Compressed.gen)
  |> Array.of_list

let account key balance =
  { (Account.initialize (Account_id.create key Token_id.default)) with
    balance = Currency.Balance.of_nanomina_int_exn balance
  }

let test_ledger_root () =
  List.iter [ 0; 1; 2; 3; 5; 8 ] ~f:(fun n ->
      let accounts =
        List.init n ~f:(fun i -> account keys.(i) (1_000 * (i + 1)))
      in
      let depth = 4 in
      let expected =
        Mina_ledger.Ledger.with_ledger ~depth ~f:(fun ledger ->
            List.iter accounts ~f:(fun account ->
                Mina_ledger.Ledger.create_new_account_exn ledger
                  (Account.identifier account)
                  account ) ;
            Mina_ledger.Ledger.merkle_root ledger )
      in
      Alcotest.(check string)
        (sprintf "%d accounts" n)
        (Ledger_hash.to_base58_check expected)
        (Ledger_hash.to_base58_check (Staking_ledger.root ~depth accounts)) )

let test_weights () =
  let delegating = { (account keys.(1) 5) with delegate = Some keys.(2) } in
  let other_token =
    { (account keys.(2) 100) with
      token_id = Token_id.of_field (Field.of_int 2)
    }
  in
  let ledger =
    Staking_ledger.of_accounts [ account keys.(2) 7; delegating; other_token ]
  in
  let check name expected actual =
    Alcotest.(check string) name expected (Bigint.to_string actual)
  in
  check "with the delegation" "12" (Staking_ledger.weight ledger keys.(2)) ;
  check "delegated away" "0" (Staking_ledger.weight ledger keys.(1)) ;
  check "balance" "5" (Staking_ledger.balance ledger keys.(1))

let () =
  let case name f = Alcotest.test_case name `Quick f in
  Alcotest.run "staking_ledger"
    [ ( "staking_ledger"
      , [ case "root" test_ledger_root; case "weights" test_weights ] )
    ]
