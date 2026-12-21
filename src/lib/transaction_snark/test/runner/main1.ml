let () =
  Alcotest.run "Transaction snark 1"
    [ App_state_tests.App_state.suite ()
    ; Delegate_tests.Delegate.suite ()
    ; Fee_payer_tests.Fee_payer.suite ()
    ; Permissions_tests.Permissions.suite ()
    ; Transaction_union_tests.Transaction_union.suite ()
    ; Zkapp_tokens_tests.Zkapp_tokens.suite ()
    ]
