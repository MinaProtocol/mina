open Core
open Test_stubs
module Database = Merkle_ledger.Database

module Migrated = struct
  module Account :
    Merkle_ledger.Intf.Account
      with type token_id := Token_id.t
       and type account_id := Account_id.t
       and type hashed_account_id := Hashed_account_id.t
       and type balance := Balance.t
       and type t = Mina_base.Account.Unstable.t = struct
    include Mina_base.Account.Unstable

    let token Mina_base.Account.Unstable.{ token_id; _ } = token_id

    let identifier ({ public_key; token_id; _ } : t) =
      Account_id.create public_key.curve_point token_id
  end

  module Hash = struct
    module T = struct
      type t = Md5.t [@@deriving sexp, hash, compare, bin_io_unversioned, equal]
    end

    include T

    let (eq : (t, Test_stubs.Hash_arg.t) Type_equal.t) = Type_equal.T

    include Codable.Make_base58_check (struct
      type t = T.t [@@deriving bin_io_unversioned]

      let description = "Ledger test hash"

      let version_byte = Base58_check.Version_bytes.ledger_test_hash
    end)

    include Hashable.Make_binable (Test_stubs.Hash_arg)

    (* to prevent pre-image attack,
     * important impossible to create an account such that (merge a b = hash_account account) *)

    let hash_account account =
      Md5.digest_string (Format.sprintf !"0%{sexp: Account.t}" account)

    let merge ~height a b =
      let res =
        Md5.digest_string
          (sprintf "test_ledger_%d:%s%s" height (Md5.to_hex a) (Md5.to_hex b))
      in
      res

    let empty_account = hash_account Account.empty
  end
end

module Inputs_migrated =
  Test_database_in_mem.Make_inputs (Migrated.Account) (Migrated.Hash)

module type DB_migrated =
  Test_database_in_mem.Account_Db with type account := Migrated.Account.t

module Db = Database.Make (Test_database_in_mem.Inputs)
module Db_migrated = Database.Make (Inputs_migrated)

module Db_converting =
  Merkle_ledger.Converting_merkle_tree.With_database
    (struct
      type converted_account = Mina_base.Account.Unstable.t

      let convert = Mina_base.Account.Unstable.of_stable

      let converted_equal = Mina_base.Account.Unstable.equal

      include Test_database_in_mem.Inputs
    end)
    (Db)
    (Db_migrated)

module Make (Cfg : sig
  val depth : int
end) =
struct
  let with_primary ~f = Db.with_ledger ~f ~depth:Cfg.depth

  let with_migrated ~f = Db_migrated.with_ledger ~f ~depth:Cfg.depth

  let with_instance ~f =
    let db1 = Db.create ~depth:Cfg.depth () in
    let db2 = Db_migrated.create ~depth:Cfg.depth () in
    let ledger = Db_converting.of_ledgers db1 db2 in
    try
      let result = f ledger in
      Db_converting.close ledger ; result
    with exn -> Db_converting.close ledger ; raise exn

  let existing_account_exn account =
    let action, location = Or_error.ok_exn account in
    match action with
    | `Existed ->
        failwith "Expected to allocate a new account"
    | `Added ->
        location

  let create_new_converting_account_exn mdb account =
    let public_key = Account.identifier account in
    Db_converting.get_or_create_account mdb public_key account
    |> existing_account_exn

  let create_new_primary_account_exn db account =
    let public_key = Account.identifier account in
    Db.get_or_create_account db public_key account |> existing_account_exn

  let random_primary_accounts max_height =
    let num_accounts = 1 lsl max_height in
    Quickcheck.random_value
      (Quickcheck.Generator.list_with_length num_accounts Account.gen)

  let populate_primary_db mdb max_height =
    random_primary_accounts max_height
    |> List.iter ~f:(fun account ->
           let action, location =
             Db.get_or_create_account mdb (Account.identifier account) account
             |> Or_error.ok_exn
           in
           match action with
           | `Added ->
               ()
           | `Existed ->
               Db.set mdb location account )

  let populate_converting_ledger ledger max_height =
    let primary_ledger = Db_converting.primary_ledger ledger in
    random_primary_accounts max_height
    |> List.iter ~f:(fun account ->
           let action, location =
             Db_converting.get_or_create_account ledger
               (Account.identifier account)
               account
             |> Or_error.ok_exn
           in
           ( match action with
           | `Added ->
               ()
           | `Existed ->
               Db_converting.set ledger location account ) ;
           assert (
             Account.equal
               (Db.get primary_ledger location |> Option.value_exn)
               account ) )

  let test_section_name =
    Printf.sprintf "In-memory converting db (depth %d)" Cfg.depth

  let test_stack = Stack.create ()

  let add_test ?(speed = `Quick) name f =
    Alcotest.test_case name speed f |> Stack.push test_stack

  let () =
    add_test "add and retrieve an account" (fun () ->
        with_instance ~f:(fun db ->
            let account = Quickcheck.random_value Account.gen in
            let location = create_new_converting_account_exn db account in
            let stored_migrated_account =
              let migrated_db = Db_converting.converting_ledger db in
              Option.value_exn (Db_migrated.get migrated_db location)
            in
            [%test_eq: Account.t]
              (Option.value_exn (Db_converting.get db location))
              account ;
            [%test_eq: Migrated.Account.t] stored_migrated_account
              (Db_converting.convert account) ) )

  let () =
    add_test "add an account, migrate, retrieve" (fun () ->
        with_primary ~f:(fun primary ->
            let account = Quickcheck.random_value Account.gen in
            let location = create_new_primary_account_exn primary account in
            with_migrated ~f:(fun migrated ->
                (* We don't need the actual converting ledger for this test,
                   only the side effect of migration *)
                let _converting =
                  Db_converting.of_ledgers_with_migration primary migrated
                in
                let stored_migrated_account =
                  Option.value_exn (Db_migrated.get migrated location)
                in
                [%test_eq: Migrated.Account.t] stored_migrated_account
                  (Db_converting.convert account) ) ) )

  let () =
    add_test "create random ledger, migrate, test iteration order" (fun () ->
        with_primary ~f:(fun primary ->
            let depth = Db.depth primary in
            let max_height = Int.min 5 depth in
            populate_primary_db primary max_height ;
            with_migrated ~f:(fun migrated ->
                let _converting =
                  Db_converting.of_ledgers_with_migration primary migrated
                in
                assert (
                  Db.num_accounts primary = Db_migrated.num_accounts migrated ) ;
                Db.iteri primary ~f:(fun idx primary_account ->
                    let stored_migrated_account =
                      Db_migrated.get_at_index_exn migrated idx
                    in
                    [%test_eq: Migrated.Account.t] stored_migrated_account
                      (Db_converting.convert primary_account) ) ) ) )

  let () =
    add_test
      "sync detection fails without crashing after accounts are added at high \
       addresses" (fun () ->
        with_primary ~f:(fun primary ->
            let depth = Db.depth primary in
            let max_height = Int.min 5 depth - 1 in
            populate_primary_db primary max_height ;
            with_migrated ~f:(fun migrated ->
                let _converting =
                  Db_converting.of_ledgers_with_migration primary migrated
                in
                let additional_account = Quickcheck.random_value Account.gen in
                let high_index = (1 lsl Int.min 5 depth) - 1 in
                let additional_account_addr =
                  Db.Addr.of_int_exn ~ledger_depth:depth high_index
                in
                (* Using set_batch_accounts with a high address like this leaves
                   the databases in an inconsistent state, because it updates
                   the last added account in the databases but doesn't fill in
                   the accounts at lower addresses. This state is similar to
                   what you might get after an incomplete ledger sync. *)
                Db.set_batch_accounts primary
                  [ (additional_account_addr, additional_account) ] ;
                Db_migrated.set_batch_accounts migrated
                  [ ( additional_account_addr
                    , Db_converting.convert additional_account )
                  ] ;
                assert (Db_converting.dbs_synced primary migrated) ) ) )

  let () =
    add_test "sync detection fails after converting ledger account is mutated"
      (fun () ->
        with_primary ~f:(fun primary ->
            let depth = Db.depth primary in
            let max_height = Int.min 5 depth in
            populate_primary_db primary max_height ;
            let account_to_mutate = Db.get_at_index_exn primary 0 in
            let new_balance, _overflow_flag =
              Balance.add_amount_flagged account_to_mutate.balance
                Currency.Amount.one
            in
            let mutated_account =
              Db_converting.convert
                { account_to_mutate with balance = new_balance }
            in
            with_migrated ~f:(fun migrated ->
                let _converting =
                  Db_converting.of_ledgers_with_migration primary migrated
                in
                Db_migrated.set_at_index_exn migrated 0 mutated_account ;
                assert (not (Db_converting.dbs_synced primary migrated)) ) ) )

  let () =
    add_test "create converting ledger, populate randomly, test iteration order"
      (fun () ->
        with_primary ~f:(fun primary ->
            let depth = Db.depth primary in
            let max_height = Int.min 5 depth in
            with_migrated ~f:(fun migrated ->
                let converting = Db_converting.of_ledgers primary migrated in
                populate_converting_ledger converting max_height ;
                assert (
                  Db.num_accounts primary = Db_migrated.num_accounts migrated ) ;
                Db.iteri primary ~f:(fun idx primary_account ->
                    let stored_migrated_account =
                      Db_migrated.get_at_index_exn migrated idx
                    in
                    [%test_eq: Migrated.Account.t] stored_migrated_account
                      (Db_converting.convert primary_account) ) ) ) )

  let tests =
    let actual_tests = Stack.fold test_stack ~f:(fun l t -> t :: l) ~init:[] in
    (test_section_name, actual_tests)
end

let tests =
  let module Tests = Make (struct
    let depth = 30
  end) in
  [ Tests.tests ]

module Rocksdb_migrated_inputs
    (Keys : Merkle_ledger.Intf.LOOKUP_KEYS
              with type key := Hashed_account_id.Public_key_hash.t
               and type token_id := Token_id.t
               and type account_id := Hashed_account_id.t) =
struct
  include Inputs_migrated
  module Kvdb = Rocksdb.Database
  module Lookup_keys = Keys
end

module Sexp_db_migrated =
  Database.Make (Rocksdb_migrated_inputs (Test_lookup_keys.Hashed_sexp_keys))
module Public_key_hash_db_migrated =
  Database.Make (Rocksdb_migrated_inputs (Test_lookup_keys.Public_key_hash_keys))

module Make_rocksdb_converting (Db_migrated : DB_migrated) =
  Merkle_ledger.Converting_merkle_tree.With_database
    (struct
      type converted_account = Mina_base.Account.Unstable.t

      let convert = Mina_base.Account.Unstable.of_stable

      let converted_equal = Mina_base.Account.Unstable.equal

      include Test_database_in_mem.Inputs
    end)
    (Test_lookup_keys.Sexp_db)
    (Db_migrated)

module Sexp_converting = Make_rocksdb_converting (Sexp_db_migrated)
module Public_key_hash_converting =
  Make_rocksdb_converting (Public_key_hash_db_migrated)

let remigrates_other_lookup_keys () =
  let depth = Test_lookup_keys.depth in
  let logger = Logger.null () in
  Test_lookup_keys.with_directory ~f:(fun primary_directory ->
      Test_lookup_keys.with_directory ~f:(fun converting_directory ->
          let accounts =
            Quickcheck.random_value
              (Quickcheck.Generator.list_with_length 8 Account.gen)
          in
          let ledger =
            Sexp_converting.create
              ~config:
                (In_directories { primary_directory; converting_directory })
              ~logger ~depth ()
          in
          List.iter accounts ~f:(fun account ->
              ignore
                ( Sexp_converting.get_or_create_account ledger
                    (Account.identifier account)
                    account
                  |> Or_error.ok_exn
                  : [ `Added | `Existed ] * Sexp_converting.Location.t ) ) ;
          Sexp_converting.close ledger ;
          let ledger =
            Public_key_hash_converting.create
              ~config:
                (In_directories { primary_directory; converting_directory })
              ~logger ~depth ()
          in
          let migrated = Public_key_hash_converting.converting_ledger ledger in
          List.iter accounts ~f:(fun account ->
              let account_id = Account.identifier account in
              [%test_eq: Public_key_hash_converting.Location.t option]
                (Public_key_hash_db_migrated.location_of_account migrated
                   account_id )
                (Public_key_hash_converting.location_of_account ledger
                   account_id ) ) ;
          Public_key_hash_converting.close ledger ) )

let tests =
  tests
  @ [ ( "Converting db lookup keys"
      , [ Alcotest.test_case
            "a converting db with other lookup keys is remigrated" `Quick
            remigrates_other_lookup_keys
        ] )
    ]
