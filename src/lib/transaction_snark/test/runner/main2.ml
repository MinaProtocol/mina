let () =
  Alcotest.run "Transaction snark 2"
    [ Transaction_snark_tests_access_permission
      .Transaction_snark_test_access_permission
      .suite ()
    ; Account_timing_tests.Account_timing.suite ()
    ; Token_symbol_tests.Token_symbol.suite ()
    ; Voting_for_tests.Voting_for.suite ()
    ; Account_update_precondition_tests.Zkapp_preconditions.suite ()
    ; Zkapp_uri_tests.Zkapp_uri.suite ()
    ]
