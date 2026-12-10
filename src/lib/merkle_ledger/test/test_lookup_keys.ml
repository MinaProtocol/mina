open Core
open Test_stubs

module Ids = struct
  module Key = Key
  module Token_id = Token_id
  module Account_id = Account_id
end

module Sexp_keys = Merkle_ledger.Lookup_keys.Sexp (Ids)
module Binary_keys = Merkle_ledger.Lookup_keys.Binary (Ids)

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
      ] )
  ]
