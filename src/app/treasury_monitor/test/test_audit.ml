(* test_audit.ml -- the alerts, on an archive made up here *)

open Core
open Signature_lib
open Mina_base
open Treasury_monitor_lib
module Field = Snark_params.Tick.Field

let big = Bigint.of_int

let keys =
  Quickcheck.random_value ~seed:(`Deterministic "treasury monitor")
    (Quickcheck.Generator.list_with_length 8 Public_key.Compressed.gen)
  |> Array.of_list

let owner = keys.(0)

let proposal_key = Archive.base58 keys.(1)

let voters = Array.sub keys ~pos:2 ~len:6

let account key balance =
  { (Account.initialize (Account_id.create key Token_id.default)) with
    balance = Currency.Balance.of_nanomina_int_exn balance
  }

(* An archive with one proposal, for a tenth of a treasury of 1000. With a
   total currency of 200000 it needs a participation of 4060 and an approval of
   6099 basis points. Each voter has a weight of 1500. *)

let ledger_hash = Ledger_hash.of_hash (Field.of_int 42)

let total_currency = big 200_000

let staking_ledger =
  Staking_ledger.of_accounts
    ( account owner 1_000
    :: Array.to_list (Array.map voters ~f:(fun key -> account key 1_500)) )

let now = Time.of_span_since_epoch (Time.Span.of_day 20_000.)

let config =
  { Audit.from = 1
  ; owner = Archive.base58 owner
  ; max_tip_age = Time.Span.of_min 30.
  ; acknowledged = String.Set.empty
  ; staking_ledger = (fun _ -> Ok staking_ledger)
  }

let key_fields (key : Public_key.Compressed.t) =
  [ key.x; (if key.is_odd then Field.one else Field.zero) ]

let vote voter choice =
  Array.of_list (Field.of_int choice :: key_fields voters.(voter))

let yes voter = vote voter 1

let no voter = vote voter 2

let field big = Field.of_string (Bigint.to_string big)

let update ?(events = []) ?(actions = []) ?(change = 0)
    ?(authorization = "Proof") ~height account : Archive.update =
  let public_key, token =
    match account with
    | `Owner ->
        (config.owner, Archive.default_token)
    | `Proposal ->
        (proposal_key, Archive.proposal_token owner)
  in
  { height
  ; tx_hash = sprintf "tx%d" height
  ; public_key
  ; token
  ; balance_change = big change
  ; authorization
  ; events
  ; actions
  }

let tally_event ?(result = 1) ~yay ~nay () =
  Array.of_list
    ( [ Field.of_int 4 ]
    @ key_fields keys.(1)
    @ List.map [ 0; yay; nay; 0; result ] ~f:Field.of_int
    @ key_fields keys.(3) )

let execution_event amount =
  Array.of_list
    ( [ Field.of_int 1 ]
    @ key_fields keys.(1)
    @ [ Field.of_int amount ]
    @ key_fields keys.(3) )

let proposal_account ~votes ~height status : Archive.account =
  { height
  ; balance = Bigint.zero
  ; state =
      [| Field.zero
       ; Field.of_int 100
       ; Field.zero
       ; (ledger_hash :> Field.t)
       ; field total_currency
       ; Field.of_int status
       ; Field.zero
       ; Field.zero
      |]
  ; action_state = Vote.action_state (List.map votes ~f:List.return)
  }

let contract : Archive.account =
  { height = 1
  ; balance = big 1_000
  ; state = Array.create ~len:8 Field.zero
  ; action_state = Field.zero
  }

(* [votes] at height 2 and [tally] at height 3, where [status] is the result *)
let archive ?(status = 1) ?tally ?(updates = []) votes : Archive.t =
  { tip = { height = 5; slot = 5; timestamp = now; blocks = 5 }
  ; owner = [ contract ]
  ; pause_controller = [ contract ]
  ; proposals =
      String.Map.singleton proposal_key
        [ proposal_account ~votes:[] ~height:1 0
        ; proposal_account ~votes ~height:2 0
        ; proposal_account ~votes ~height:3 status
        ]
  ; updates =
      List.map votes ~f:(fun vote ->
          update `Proposal ~height:2 ~actions:[ vote ] )
      @ Option.value_map tally ~default:[] ~f:(fun event ->
            [ update `Owner ~height:3 ~events:[ event ] ] )
      @ updates
  ; staking_ledgers = [ (ledger_hash, total_currency) ]
  }

let alerts ?(config = config) archive = (Audit.run config ~now archive).alerts

let check_silent name ?config archive =
  Alcotest.(check (list string))
    name []
    (List.map (alerts ?config archive) ~f:(fun alert -> alert.message))

let check_critical name ?config ~substring archive =
  match alerts ?config archive with
  | [ { severity = Critical; message; _ } ]
    when String.is_substring message ~substring ->
      ()
  | alerts ->
      Alcotest.failf "%s: expected one alert with %S, got %s" name substring
        (Sexp.to_string_hum ([%sexp_of: Audit.alert list] alerts))

let approving = [ yes 0; yes 1; no 2 ]

let honest_tally = tally_event ~yay:3_000 ~nay:1_500 ()

let test_honest_results () =
  check_silent "approved" (archive approving ~tally:honest_tally) ;
  check_silent "rejected"
    (archive ~status:2
       [ yes 0; no 1; no 2 ]
       ~tally:(tally_event ~result:2 ~yay:1_500 ~nay:3_000 ()) ) ;
  check_silent "undecided" (archive ~status:0 approving)

let test_approval_without_votes () =
  check_critical "too few yes votes"
    ~substring:"EXPLOIT: APPROVED WITHOUT ENOUGH VOTES (rejected"
    (archive [ yes 0; no 1; no 2 ] ~tally:honest_tally) ;
  check_critical "too little participation"
    ~substring:
      "EXPLOIT: APPROVED WITHOUT ENOUGH VOTES (not enough participation"
    (archive [ yes 0; yes 1 ] ~tally:honest_tally) ;
  check_critical "no votes at all"
    ~substring:"EXPLOIT: APPROVED WITHOUT ENOUGH VOTES"
    (archive [] ~tally:honest_tally) ;
  check_critical "one key that votes again and again"
    ~substring:"EXPLOIT: APPROVED WITHOUT ENOUGH VOTES"
    (archive [ yes 0; yes 0; yes 0 ] ~tally:honest_tally) ;
  check_critical "approval without a tally"
    ~substring:"approved without a tally" (archive approving)

let test_forged_tally () =
  check_critical "votes that nobody cast"
    ~substring:"EXPLOIT: THE TALLY IS FORGED"
    (archive approving ~tally:(tally_event ~yay:9_000 ~nay:0 ())) ;
  check_critical "a rejection that the votes do not support"
    ~substring:"rejected, but the votes say approved"
    (archive ~status:2 approving
       ~tally:(tally_event ~result:2 ~yay:0 ~nay:4_500 ()) )

let test_result_against_its_own_count () =
  check_critical "approved, although it counts a rejection"
    ~substring:"EXPLOIT: APPROVED WITHOUT ENOUGH VOTES (rejected"
    (archive
       [ yes 0; no 1; no 2 ]
       ~tally:(tally_event ~yay:1_500 ~nay:3_000 ()) ) ;
  check_critical "rejected, although it counts an approval"
    ~substring:"rejected, but the votes say approved"
    (archive ~status:2 approving
       ~tally:(tally_event ~result:2 ~yay:3_000 ~nay:1_500 ()) )

(* A pause in the block of the tally leaves no approved state behind. *)
let test_hidden_approval () =
  check_critical "approved and paused in one block"
    ~substring:"EXPLOIT: APPROVED WITHOUT ENOUGH VOTES"
    (archive ~status:3 [ yes 0 ] ~tally:honest_tally) ;
  let honest = archive approving ~tally:honest_tally in
  check_critical "a tally of an unknown proposal"
    ~substring:"has no proposal account"
    { honest with proposals = String.Map.empty }

(* What cannot be checked must not pass as fine. *)
let test_approval_that_cannot_be_checked () =
  let honest = archive approving ~tally:honest_tally in
  let substring = "APPROVED, BUT THE VOTES CANNOT BE CHECKED" in
  check_critical "a vote is missing from the archive" ~substring
    { honest with updates = List.tl_exn honest.updates } ;
  check_critical "no staking ledger" ~substring
    ~config:
      { config with staking_ledger = (fun _ -> Or_error.error_string "none") }
    honest ;
  check_critical "a staking ledger that the chain did not use" ~substring
    { honest with staking_ledgers = [] } ;
  check_critical "a total currency that the chain did not have" ~substring
    { honest with staking_ledgers = [ (ledger_hash, big 199_999) ] }

let test_undecided_that_cannot_be_counted () =
  let config =
    { config with staking_ledger = (fun _ -> Or_error.error_string "none") }
  in
  match alerts ~config (archive ~status:0 approving) with
  | [ { severity = Warning; message; _ } ]
    when String.is_substring message ~substring:"votes cannot be counted" ->
      ()
  | alerts ->
      Alcotest.failf "expected one warning, got %s"
        (Sexp.to_string_hum ([%sexp_of: Audit.alert list] alerts))

let test_withdrawals () =
  let with_withdrawal ?authorization ?(events = []) () =
    archive approving ~tally:honest_tally
      ~updates:[ update `Owner ~height:4 ~change:(-110) ?authorization ~events ]
  in
  check_silent "an execution"
    (with_withdrawal ~events:[ execution_event 110 ] ()) ;
  let substring = "without a proposal" in
  check_critical "no execution" ~substring (with_withdrawal ()) ;
  check_critical "another amount" ~substring
    (with_withdrawal ~events:[ execution_event 100 ] ()) ;
  let by_signature =
    with_withdrawal ~authorization:"Signature"
      ~events:[ execution_event 110 ]
      ()
  in
  check_critical "by the key of the owner" ~substring by_signature ;
  check_silent "acknowledged"
    ~config:{ config with acknowledged = String.Set.singleton "tx4" }
    by_signature

let test_archive () =
  let honest = archive approving ~tally:honest_tally in
  let with_tip tip = { honest with tip } in
  check_critical "stale" ~substring:"the archive is behind"
    (with_tip
       { honest.tip with timestamp = Time.sub now (Time.Span.of_hr 1.) } ) ;
  check_critical "gap" ~substring:"lacks 1 blocks"
    (with_tip { honest.tip with blocks = 4 }) ;
  check_critical "no pause controller" ~substring:"no pause controller"
    { honest with pause_controller = [] }

let test_period () =
  let check name slot expected =
    Alcotest.(check string)
      name expected
      ( match Audit.period ~start:100 ~duration:10 ~slot with
      | None ->
          "none"
      | Some (lifecycle, period) ->
          sprintf "%d %s" lifecycle (Audit.period_to_string period) )
  in
  check "before the start" 99 "none" ;
  check "first slot" 100 "0 proposal" ;
  check "last slot of voting" 129 "0 voting" ;
  check "cooldown" 130 "0 cooldown" ;
  check "next lifecycle" 140 "1 proposal"

let () =
  let case name f = Alcotest.test_case name `Quick f in
  Alcotest.run "audit"
    [ ( "audit"
      , [ case "honest results" test_honest_results
        ; case "approval without votes" test_approval_without_votes
        ; case "forged tally" test_forged_tally
        ; case "result against its own count" test_result_against_its_own_count
        ; case "hidden approval" test_hidden_approval
        ; case "approval that cannot be checked"
            test_approval_that_cannot_be_checked
        ; case "undecided that cannot be counted"
            test_undecided_that_cannot_be_counted
        ; case "withdrawals" test_withdrawals
        ; case "archive" test_archive
        ; case "period" test_period
        ] )
    ]
