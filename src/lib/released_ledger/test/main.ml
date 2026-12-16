open Mina_base
module Account = Released_ledger.Account
module Field = Snark_params.Tick.Field

let account : Account.t =
  { Account.empty with
    balance = Currency.Balance.of_nanomina_int_exn 7
  ; token_symbol = "SYM"
  ; permissions =
      { Permissions.user_default with
        set_verification_key = (Proof, Mina_numbers.Txn_version.of_int 2)
      }
  ; zkapp =
      Some
        { Account.default_zkapp with
          app_state = Zkapp_state.V.init ~f:Field.of_int
        ; zkapp_version = Mina_numbers.Zkapp_version.of_int 3
        ; proved_state = true
        ; zkapp_uri = "uri"
        }
  }

(* The expected hashes are [Account.digest] of the same accounts in the
   release. *)
let check_digest expected account () =
  Alcotest.(check string)
    "hash" expected
    (Field.to_string (Account.digest account))

let () =
  Alcotest.run "released_ledger"
    [ ( "account hash"
      , [ Alcotest.test_case "empty account" `Quick
            (check_digest
               "28328037583256331742860088544984623105766605252477591487013162091232255973154"
               Account.empty )
        ; Alcotest.test_case "zkApp account" `Quick
            (check_digest
               "28467744355239927563203318504040875168767711198370592548650432153497424720310"
               account )
        ] )
    ]
