(* Benchmark for the cost of account lookups in transaction application.

   Applies blocks of transactions over a RocksDB-backed ledger in the two ways
   the daemon does:
   - applying a block: preload the accounts the block touches into a mask,
     then apply its transactions there, maintaining merkle hashes;
   - packing a block: apply each transaction in its own mask over a ledger
     that maintains no merkle hashes, with no preloading.
   The lookup of an account's location is also timed on its own.

   Every sender in a block is distinct and each block starts from the same
   base ledger, so no lookup is answered by an earlier transaction's writes.

   The database is kept in [-dir] and reused if it is already there. Results
   are printed as [case,round,microseconds per operation]. *)

open Core
open Mina_base
open Signature_lib
module Ledger = Mina_ledger.Ledger
module Non_hashing_ledger = Ledger.Non_hashing_ledger
module Transaction_logic_tests = Mina_transaction_logic.For_tests

let constraint_constants =
  Genesis_constants.For_unit_tests.Constraint_constants.t

let signature_kind = Mina_signature_kind.Testnet

let global_slot = Transaction_logic_tests.txn_global_slot

let txn_state_view = Transaction_logic_tests.view

let random_values ~seed ~n gen =
  Quickcheck.random_value ~seed:(`Deterministic seed)
    (Quickcheck.Generator.list_with_length n gen)

let account_id pk = Account_id.create pk Token_id.default

let populate ~directory_name ~depth pks =
  let db = Ledger.Db.create ~directory_name ~depth () in
  List.mapi pks ~f:(fun i pk ->
      ( Ledger.Addr.of_int_exn ~ledger_depth:depth i
      , Account.create (account_id pk)
          (Currency.Balance.of_mina_int_exn 1_000_000) ) )
  |> List.chunks_of ~length:10_000
  |> List.iter ~f:(Ledger.Db.set_batch_accounts db) ;
  Ledger.Db.close db

let spec sender receiver : Transaction_logic_tests.Transaction_spec.t =
  { fee = Currency.Fee.of_mina_int_exn 1
  ; sender = (sender, Mina_numbers.Account_nonce.zero)
  ; receiver
  ; amount = Currency.Amount.of_mina_int_exn 10
  }

let payment sender receiver =
  Mina_transaction.Transaction.Command
    (User_command.Signed_command
       (Transaction_logic_tests.command_send (spec sender receiver)) )

let zkapp sender receiver =
  Mina_transaction.Transaction.Command
    (User_command.Zkapp_command
       (Transaction_logic_tests.account_update_send ~double_sender_nonce:false
          (spec sender receiver) ) )

let assert_applied status =
  if not (Transaction_status.equal status Transaction_status.Applied) then
    failwithf "transaction failed: %s"
      (Yojson.Safe.to_string (Transaction_status.to_yojson status))
      ()

let apply_block base txns =
  let mask =
    Ledger.register_mask base (Ledger.Mask.create ~depth:(Ledger.depth base) ())
  in
  List.concat_map txns ~f:Mina_transaction.Transaction.accounts_referenced
  |> Account_id.Set.of_list |> Set.to_list
  |> Ledger.unsafe_preload_accounts_from_parent mask ;
  Ledger.apply_transactions ~signature_kind ~constraint_constants ~global_slot
    ~txn_state_view mask txns
  |> Or_error.ok_exn
  |> List.iter ~f:(fun applied ->
         assert_applied
           (Mina_transaction_logic.Transaction_applied.transaction_with_status
              applied )
             .status ) ;
  ignore (Ledger.unregister_mask_exn ~loc:__LOC__ mask : Ledger.unattached_mask)

let pack_block base txns =
  let ledger = Non_hashing_ledger.of_ledger base in
  List.iter txns ~f:(fun txn ->
      Non_hashing_ledger.within_mask ledger ~f:(fun mask ->
          Non_hashing_ledger.apply_transactions ~signature_kind
            ~constraint_constants ~global_slot ~txn_state_view mask [ txn ] )
      |> Or_error.ok_exn
      |> List.iter ~f:(fun applied ->
             assert_applied
               (Mina_transaction_logic.Transaction_applied
                .transaction_with_status applied )
                 .status ) )

let main ~dir ~depth ~n_accounts ~n_blocks ~block_size ~rounds =
  let n_txns = n_blocks * block_size in
  let senders = random_values ~seed:"senders" ~n:n_txns Keypair.gen in
  let existing =
    random_values ~seed:"existing" ~n:n_txns Public_key.Compressed.gen
  in
  let missing =
    random_values ~seed:"missing" ~n:n_txns Public_key.Compressed.gen
  in
  if not (Sys_unix.file_exists_exn dir) then
    populate ~directory_name:dir ~depth
      ( List.map senders ~f:(fun kp -> Public_key.compress kp.public_key)
      @ existing
      @ random_values ~seed:"others"
          ~n:(n_accounts - (2 * n_txns))
          Public_key.Compressed.gen ) ;
  let base =
    Ledger.of_database (Ledger.Db.create ~directory_name:dir ~depth ())
  in
  let blocks make receivers =
    List.map2_exn senders receivers ~f:make |> List.chunks_of ~length:block_size
  in
  let lookup ~expected pks =
    let ids = List.map pks ~f:account_id in
    fun () ->
      List.iter ids ~f:(fun id ->
          let found = Option.is_some (Ledger.location_of_account base id) in
          assert (Bool.equal found expected) )
  in
  let workloads =
    [ ("payment-existing", blocks payment existing)
    ; ("payment-new", blocks payment missing)
    ; ("zkapp-existing", blocks zkapp existing)
    ]
  in
  let cases =
    ("lookup-hit", lookup ~expected:true existing)
    :: ("lookup-miss", lookup ~expected:false missing)
    :: List.concat_map workloads ~f:(fun (name, blocks) ->
           [ ("apply/" ^ name, fun () -> List.iter blocks ~f:(apply_block base))
           ; ("pack/" ^ name, fun () -> List.iter blocks ~f:(pack_block base))
           ] )
  in
  (* Round 0 warms the caches and is not reported. *)
  for round = 0 to rounds do
    List.iter cases ~f:(fun (name, run) ->
        Gc.full_major () ;
        let start = Time_ns.now () in
        run () ;
        let elapsed = Time_ns.diff (Time_ns.now ()) start in
        if round > 0 then
          printf "%s,%d,%.3f\n%!" name round
            (Time_ns.Span.to_us elapsed /. float_of_int n_txns) )
  done

let () =
  Command_unix.run
  @@ Command.basic ~summary:"Account lookup cost in transaction application"
       (let%map_open.Command dir =
          flag "-dir" (required string) ~doc:"PATH ledger database"
        and depth =
          flag "-depth" (optional_with_default 35 int) ~doc:"N ledger depth"
        and n_accounts =
          flag "-accounts"
            (optional_with_default 200_000 int)
            ~doc:"N accounts in the ledger"
        and n_blocks =
          flag "-blocks" (optional_with_default 2 int) ~doc:"N blocks per round"
        and block_size =
          flag "-block-size"
            (optional_with_default 128 int)
            ~doc:"N transactions per block"
        and rounds =
          flag "-rounds" (optional_with_default 10 int) ~doc:"N timed rounds"
        in
        fun () -> main ~dir ~depth ~n_accounts ~n_blocks ~block_size ~rounds )
