let () =
  Alcotest.run "Transaction snark 3"
    [ Account_update_network_id.suite ()
    ; Multisig_tests.Multisig_account.suite ()
    ; Ring_sig_tests.Ring_sig.suite ()
    ; Verification_key_tests.Verification_key.suite ()
    ; Verification_key_permission_tests.Verification_key_permission.suite ()
    ; Zkapp_deploy_tests.Zkapp_deploy.suite ()
    ; Zkapp_failure_tests.Zkapp_failure.suite ()
    ; Zkapp_payments_tests.Zkapp_payments.suite ()
    ]
