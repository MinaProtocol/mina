open Alcotest

let () =
  run "transaction logic"
    [ Transaction_logic.
        ( "transaction logic"
        , [ test_case "Simple funds transfer" `Quick simple_payment
          ; test_case "Fee payer cannot be different than sender" `Quick
              simple_payment_signer_different_from_fee_payer
          ; test_case
              "Coinbase transaction creates accounts in the correct order (no \
               fee transfer)"
              `Quick
              (coinbase_order_of_created_accounts_is_correct
                 ~with_fee_transfer:false )
          ; test_case
              "Coinbase transaction creates accounts in the correct order \
               (with fee transfer)"
              `Quick
              (coinbase_order_of_created_accounts_is_correct
                 ~with_fee_transfer:true )
          ] )
    ; Transaction_logic.
        ( "active stake increase"
        , [ test_case "Payment between staking accounts" `Quick
              (payment_active_stake_increase ~sender_staking:true
                 ~receiver_staking:true ~expected:(minus_mina 1) )
          ; test_case "Payment from a staking account" `Quick
              (payment_active_stake_increase ~sender_staking:true
                 ~receiver_staking:false ~expected:(minus_mina 11) )
          ; test_case "Payment to a staking account" `Quick
              (payment_active_stake_increase ~sender_staking:false
                 ~receiver_staking:true ~expected:(mina 10) )
          ; test_case "Payment between non-staking accounts" `Quick
              (payment_active_stake_increase ~sender_staking:false
                 ~receiver_staking:false ~expected:Currency.Amount.Signed.zero )
          ; test_case "Coinbase to a new account" `Quick
              (coinbase_active_stake_increase ~receiver_exists:false)
          ; test_case "Coinbase to a non-staking account" `Quick
              (coinbase_active_stake_increase ~receiver_exists:true)
          ; test_case "zkApp transfer to a staking account" `Quick
              (zkapp_active_stake_increase ~amount:10 ~expected_status:true
                 ~expected:(mina 9) )
          ; test_case "Failed zkApp transfer only charges the fee payer" `Quick
              (zkapp_active_stake_increase ~amount:60 ~expected_status:false
                 ~expected:(minus_mina 1) )
          ] )
    ]
