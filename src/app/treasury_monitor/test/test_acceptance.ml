(* test_acceptance.ml -- the acceptance rule. The expected values are those of
   the contract's own tests (boundaries.proof-off.test.ts), with the
   participation limits of the Test Phase treasury, except where noted. *)

open Core
open Treasury_monitor_lib

let big = Bigint.of_int

let max_uint64 = Bigint.of_string "18446744073709551615"

let test_criteria () =
  let check name ~amount ~participation_bp ~approval_bp =
    let criteria =
      Acceptance.criteria ~amount:(Bigint.of_string amount)
        ~treasury_balance:max_uint64 ~total_currency:(big 10_000)
      |> Or_error.ok_exn
    in
    Alcotest.(check string)
      name
      (sprintf "%d %d" participation_bp approval_bp)
      (sprintf "%s %s"
         (Bigint.to_string criteria.required_participation)
         (Bigint.to_string criteria.required_approval_bp) )
  in
  check "zero" ~amount:"0" ~participation_bp:100 ~approval_bp:5_100 ;
  check "one unit" ~amount:"1" ~participation_bp:100 ~approval_bp:5_100 ;
  check "maximum" ~amount:"18446744073709551615" ~participation_bp:250
    ~approval_bp:7_000 ;
  Alcotest.(check bool)
    "a treasury without a balance" true
    (Or_error.is_error
       (Acceptance.criteria ~amount:(big 1) ~treasury_balance:Bigint.zero
          ~total_currency:(big 1) ) )

(* By hand, for a tenth of the treasury: the ratio is 1000, the participation
   curve 1000 * 10000 / (1000 + 450) = 6896 and the approval curve
   1000 * 10000 / (1000 + 900) = 5263. *)
let test_criteria_between_the_ends () =
  let criteria =
    Acceptance.criteria ~amount:(big 100) ~treasury_balance:(big 1_000)
      ~total_currency:(big 10_000)
    |> Or_error.ok_exn
  in
  Alcotest.(check string)
    "participation" "203"
    (Bigint.to_string criteria.required_participation) ;
  Alcotest.(check string)
    "approval" "6099"
    (Bigint.to_string criteria.required_approval_bp)

let test_outcome () =
  let check name (yay, nay, abstain) expected =
    Alcotest.(check string)
      name
      (Acceptance.outcome_to_string expected)
      ( Acceptance.outcome
          { required_participation = big 10_000
          ; required_approval_bp = big 6_000
          }
          { yay = big yay; nay = big nay; abstain = big abstain }
      |> Acceptance.outcome_to_string )
  in
  check "no votes" (0, 0, 0) Participation_not_met ;
  check "abstain only" (0, 0, 10_000) No_decisive_votes ;
  check "one below quorum" (6_000, 3_999, 0) Participation_not_met ;
  check "exact thresholds" (6_000, 4_000, 0) Approved ;
  check "above thresholds" (6_001, 4_000, 0) Approved ;
  check "one below approval" (5_999, 4_001, 0) Rejected

let () =
  let case name f = Alcotest.test_case name `Quick f in
  Alcotest.run "acceptance"
    [ ( "acceptance"
      , [ case "criteria" test_criteria
        ; case "criteria between the ends" test_criteria_between_the_ends
        ; case "outcome" test_outcome
        ] )
    ]
