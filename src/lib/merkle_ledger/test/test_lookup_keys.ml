open Core
open Test_stubs

module Ids = struct
  module Key = Key
  module Token_id = Token_id
  module Account_id = Account_id
end

module Sexp_keys = Merkle_ledger.Lookup_keys.Sexp (Ids)
module Binary_keys = Merkle_ledger.Lookup_keys.Binary (Ids)

module Public_key_hash_keys = Merkle_ledger.Lookup_keys.Public_key_hash (struct
  include Ids
  module Hashed_account_id = Hashed_account_id
end)

module Hashed_sexp_keys = Merkle_ledger.Lookup_keys.Sexp (struct
  module Key = Hashed_account_id.Public_key_hash
  module Token_id = Token_id

  module Account_id = struct
    include Hashed_account_id

    let public_key = public_key_hash
  end
end)

let key =
  Signature_lib.Public_key.Compressed.of_base58_check_exn
    "B62qiy32p8kAKnny8ZFwoMhYpBppM1DWVCqAPBYNcXnsAHhnfAAuXgg"

let token_id =
  Account_id.derive_token_id ~owner:(Account_id.create key Token_id.default)

let account_id = Account_id.create key token_id

let to_hex bigstring =
  Bigstring.to_string bigstring
  |> String.concat_map ~f:(fun c -> sprintf "%02x" (Char.to_int c))

let check_keys ~to_string
    (module Keys : Merkle_ledger.Intf.LOOKUP_KEYS
      with type key = Key.t
       and type token_id = Token_id.t
       and type account_id = Account_id.t ) ~account_location ~token_owner
    ~tokens () =
  [%test_eq: string]
    (to_string (Keys.account_location account_id))
    account_location ;
  [%test_eq: string] (to_string (Keys.token_owner token_id)) token_owner ;
  [%test_eq: string] (to_string (Keys.tokens key)) tokens

let public_key_hash_keys_unchanged () =
  let hashed_account_id = Hashed_account_id.of_account_id account_id in
  [%test_eq: string]
    (to_hex (Public_key_hash_keys.account_location hashed_account_id))
    "0127bf096f560a3f21b1f5cf4e7bcfa95f0d18fecc9d4339f67a9a43bfa98271363fb44b69024a6848f6d8ffe82557fe53d889239da18941847fc83cdfc47f541c" ;
  [%test_eq: string]
    (to_hex (Public_key_hash_keys.token_owner token_id))
    "023fb44b69024a6848f6d8ffe82557fe53d889239da18941847fc83cdfc47f541c" ;
  [%test_eq: string]
    (to_hex
       (Public_key_hash_keys.tokens
          (Hashed_account_id.public_key_hash hashed_account_id) ) )
    "0327bf096f560a3f21b1f5cf4e7bcfa95f0d18fecc9d4339f67a9a43bfa9827136"

module Rocksdb_inputs
    (Keys : Merkle_ledger.Intf.LOOKUP_KEYS
              with type key := Hashed_account_id.Public_key_hash.t
               and type token_id := Token_id.t
               and type account_id := Hashed_account_id.t) =
struct
  include Test_database_in_mem.Inputs
  module Kvdb = Rocksdb.Database
  module Lookup_keys = Keys
end

module Sexp_db = Merkle_ledger.Database.Make (Rocksdb_inputs (Hashed_sexp_keys))
module Public_key_hash_db =
  Merkle_ledger.Database.Make (Rocksdb_inputs (Public_key_hash_keys))

let depth = 4

let refuses ~create =
  match create () with
  | exception Merkle_ledger.Lookup_keys.Format_mismatch _ ->
      ()
  | _ ->
      failwith "Expected the database to be refused"

let with_directory ~f =
  let db = Sexp_db.create ~depth () in
  let directory = Option.value_exn (Sexp_db.get_directory db) in
  Sexp_db.close db ;
  Exn.protect
    ~f:(fun () -> f directory)
    ~finally:(fun () -> Mina_stdlib_unix.File_system.rmrf directory)

let refuses_other_format () =
  with_directory ~f:(fun directory_name ->
      let account = Quickcheck.random_value Account.gen in
      let db = Sexp_db.create ~directory_name ~depth () in
      ignore
        ( Sexp_db.get_or_create_account db (Account.identifier account) account
          |> Or_error.ok_exn
          : [ `Added | `Existed ] * Sexp_db.Location.t ) ;
      Sexp_db.close db ;
      refuses ~create:(Public_key_hash_db.create ~directory_name ~depth) ;
      let db = Sexp_db.create ~directory_name ~depth () in
      assert (
        Option.is_some
          (Sexp_db.location_of_account db (Account.identifier account)) ) ;
      Sexp_db.close db ) ;
  with_directory ~f:(fun directory_name ->
      let account = Quickcheck.random_value Account.gen in
      let db =
        Public_key_hash_db.create ~directory_name ~depth ~fresh:true ()
      in
      ignore
        ( Public_key_hash_db.get_or_create_account db
            (Account.identifier account)
            account
          |> Or_error.ok_exn
          : [ `Added | `Existed ] * Public_key_hash_db.Location.t ) ;
      Public_key_hash_db.close db ;
      refuses ~create:(Sexp_db.create ~directory_name ~depth) ;
      let db = Public_key_hash_db.create ~directory_name ~depth () in
      assert (
        Option.is_some
          (Public_key_hash_db.location_of_account db
             (Account.identifier account) ) ) ;
      Public_key_hash_db.close db )

let empty_takes_first_format () =
  with_directory ~f:(fun directory_name ->
      Public_key_hash_db.close
        (Public_key_hash_db.create ~directory_name ~depth ()) ;
      refuses ~create:(Sexp_db.create ~directory_name ~depth) )

let tests =
  [ ( "Lookup keys"
    , [ Alcotest.test_case "sexp keys are unchanged" `Quick
          (check_keys ~to_string:Bigstring.to_string
             ( module struct
               type key = Key.t

               type token_id = Token_id.t

               type account_id = Account_id.t

               include Sexp_keys
             end )
             ~account_location:
               "$B62qiy32p8kAKnny8ZFwoMhYpBppM1DWVCqAPBYNcXnsAHhnfAAuXgg!0x1C547FC4DF3CC87F844189A19D2389D853FE5725E8FFD8F648684A02694BB43F"
             ~token_owner:
               "$tid!0x1C547FC4DF3CC87F844189A19D2389D853FE5725E8FFD8F648684A02694BB43F"
             ~tokens:
               "$tids!B62qiy32p8kAKnny8ZFwoMhYpBppM1DWVCqAPBYNcXnsAHhnfAAuXgg" )
      ; Alcotest.test_case "binary keys are unchanged" `Quick
          (check_keys ~to_string:to_hex
             ( module struct
               type key = Key.t

               type token_id = Token_id.t

               type account_id = Account_id.t

               include Binary_keys
             end )
             ~account_location:
               "010f48c65bd25f85f3e4ea4efebeb75b797bd743603be04b4ead845698b76bd331003fb44b69024a6848f6d8ffe82557fe53d889239da18941847fc83cdfc47f541c"
             ~token_owner:
               "023fb44b69024a6848f6d8ffe82557fe53d889239da18941847fc83cdfc47f541c"
             ~tokens:
               "030f48c65bd25f85f3e4ea4efebeb75b797bd743603be04b4ead845698b76bd33100" )
      ; Alcotest.test_case "public key hash keys are unchanged" `Quick
          public_key_hash_keys_unchanged
      ; Alcotest.test_case "a database is refused by other lookup keys" `Quick
          refuses_other_format
      ; Alcotest.test_case
          "an empty database takes the lookup keys it is first opened with"
          `Quick empty_takes_first_format
      ] )
  ]
