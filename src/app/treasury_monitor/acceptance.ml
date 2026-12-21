(* acceptance.ml -- the acceptance rule of the treasury's proposal contract
   (calculateAcceptanceCriteria and calculateApprovalStatus in
   treasury-proposal.ts of MinaFoundation/decentralised-treasury). Every
   division truncates, as it does in the contract. The participation limits are
   those of the Test Phase treasury, which differ from the published source. *)

open Core

type votes = { yay : Bigint.t; nay : Bigint.t; abstain : Bigint.t }
[@@deriving equal, sexp_of]

let no_votes = { yay = Bigint.zero; nay = Bigint.zero; abstain = Bigint.zero }

type criteria =
  { required_participation : Bigint.t; required_approval_bp : Bigint.t }
[@@deriving equal, sexp_of]

(* The contract refuses to tally the last two, so they leave the proposal
   without a result. *)
type outcome = Approved | Rejected | Participation_not_met | No_decisive_votes
[@@deriving equal, sexp_of]

let outcome_to_string = function
  | Approved ->
      "approved"
  | Rejected ->
      "rejected"
  | Participation_not_met ->
      "not enough participation"
  | No_decisive_votes ->
      "no yes or no votes"

let basis_points = Bigint.of_int 10_000

(* ratio / (ratio + curve_constant * (1 - ratio)), in basis points *)
let curve_bp ~curve_constant ratio =
  let open Bigint in
  ratio * basis_points
  / (ratio + (curve_constant * (basis_points - ratio) / basis_points))

let threshold_bp ~lowest ~highest ~curve_constant ratio =
  let lowest = Bigint.of_int lowest and highest = Bigint.of_int highest in
  let curve = curve_bp ~curve_constant:(Bigint.of_int curve_constant) ratio in
  Bigint.(lowest + ((highest - lowest) * curve / basis_points))

let criteria ~amount ~treasury_balance ~total_currency =
  if Bigint.(treasury_balance <= zero) then
    Or_error.error_string "the treasury has no balance in the staking ledger"
  else
    let ratio =
      Bigint.(min (amount * basis_points / treasury_balance) basis_points)
    in
    let participation_bp =
      threshold_bp ~lowest:100 ~highest:250 ~curve_constant:500 ratio
    in
    Ok
      { required_participation =
          Bigint.(total_currency * participation_bp / basis_points)
      ; required_approval_bp =
          threshold_bp ~lowest:5_100 ~highest:7_000 ~curve_constant:1_000 ratio
      }

let outcome { required_participation; required_approval_bp }
    { yay; nay; abstain } =
  let open Bigint in
  let decisive = yay + nay in
  if decisive + abstain < required_participation then Participation_not_met
  else if decisive = zero then No_decisive_votes
  else if yay * basis_points / decisive >= required_approval_bp then Approved
  else Rejected
