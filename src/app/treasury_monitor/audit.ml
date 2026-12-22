(* audit.ml -- checks what the archive holds against the rules of the treasury.
   The tally is checked without trusting it: the votes are counted again, and
   an approval that they do not support is an exploit. *)

open Core
open Mina_base
module Field = Snark_params.Tick.Field

type severity = Warning | Critical [@@deriving equal, sexp_of]

(* The error can name files and hosts of this machine, so it is apart from the
   message, which can be sent elsewhere. *)
type alert = { severity : severity; message : string; error : Error.t option }
[@@deriving sexp_of]

let alert ?error severity fmt =
  ksprintf (fun message -> { severity; message; error }) fmt

type status = Undecided | Approved | Rejected | Paused | Invalid of string
[@@deriving equal, sexp_of]

let status field =
  match Field.to_string field with
  | "0" ->
      Undecided
  | "1" ->
      Approved
  | "2" ->
      Rejected
  | "3" ->
      Paused
  | other ->
      Invalid other

let status_to_string = function
  | Undecided ->
      "undecided"
  | Approved ->
      "approved"
  | Rejected ->
      "rejected"
  | Paused ->
      "paused"
  | Invalid field ->
      "invalid status " ^ field

let bigint field = Bigint.of_string (Field.to_string field)

let mina amount =
  let nano = Bigint.of_int 1_000_000_000 in
  let sign = if Bigint.(amount < zero) then "-" else "" in
  let amount = Bigint.abs amount in
  sprintf "%s%s.%09d MINA" sign
    (Bigint.to_string Bigint.(amount / nano))
    (Bigint.to_int_exn Bigint.(rem amount nano))

module Event = struct
  type tally = { proposal : string; votes : Acceptance.votes; result : status }

  type execution = { proposal : string; amount : Bigint.t }

  type t = Tallied of tally | Executed of execution | Other

  (* o1js numbers the events of a contract by the order of their names. *)
  let executed = "1"

  let tallied = "4"

  let of_fields event =
    let open Or_error.Let_syntax in
    let proposal event =
      let%map key = Vote.public_key ~x:event.(1) ~is_odd:event.(2) in
      Archive.base58 key
    in
    match Array.to_list event |> List.hd |> Option.map ~f:Field.to_string with
    | Some index when String.equal index executed ->
        let%bind event = Vote.fields ~width:6 event in
        let%map proposal = proposal event in
        Executed { proposal; amount = bigint event.(3) }
    | Some index when String.equal index tallied ->
        let%bind event = Vote.fields ~width:10 event in
        let%map proposal = proposal event in
        Tallied
          { proposal
          ; votes =
              { yay = bigint event.(4)
              ; nay = bigint event.(5)
              ; abstain = bigint event.(6)
              }
          ; result = status event.(7)
          }
    | _ ->
        Ok Other
end

type period = Proposal | Exploration | Voting | Cooldown
[@@deriving equal, sexp_of]

let period_to_string = function
  | Proposal ->
      "proposal"
  | Exploration ->
      "exploration"
  | Voting ->
      "voting"
  | Cooldown ->
      "cooldown"

(* The lifecycle and the period at [slot]; none before the first lifecycle. *)
let period ~start ~duration ~slot =
  if slot < start then None
  else
    let periods = (slot - start) / duration in
    let period =
      match periods % 4 with
      | 0 ->
          Proposal
      | 1 ->
          Exploration
      | 2 ->
          Voting
      | _ ->
          Cooldown
    in
    Some (periods / 4, period)

type config =
  { from : int
  ; owner : string
  ; max_tip_age : Time.Span.t
  ; acknowledged : String.Set.t
  ; staking_ledger : Ledger_hash.t -> Staking_ledger.t Or_error.t
  }

type count = { votes : Acceptance.votes; outcome : Acceptance.outcome }

type proposal =
  { public_key : string
  ; amount : Bigint.t
  ; lifecycle : string
  ; status : status
  ; paid_out : Bigint.t
  ; count : count Or_error.t
  }

type t = { proposals : proposal list; alerts : alert list }

(* The hash of the staking ledger with the voting weights of a proposal *)
let ledger_hash (account : Archive.account) =
  Ledger_hash.of_hash account.state.(3)

let ledger_hashes (archive : Archive.t) =
  Map.data archive.proposals |> List.concat |> List.map ~f:ledger_hash
  |> List.dedup_and_sort ~compare:Ledger_hash.compare

(* Counts the votes of a proposal as [account] left it. The votes must hash to
   the account's action state and the weights must come from the staking ledger
   of the chain, so that neither can be incomplete. *)
let count config (archive : Archive.t) ~public_key (account : Archive.account) =
  let open Or_error.Let_syntax in
  let amount = bigint account.state.(1) in
  let ledger_hash = ledger_hash account in
  let total_currency = bigint account.state.(4) in
  let%bind () =
    if
      List.exists archive.staking_ledgers ~f:(fun (hash, total) ->
          Ledger_hash.equal hash ledger_hash
          && Bigint.equal total total_currency )
    then Ok ()
    else
      Or_error.errorf
        "no block of the chain has its staking ledger %s with a total currency \
         of %s"
        (Ledger_hash.to_base58_check ledger_hash)
        (mina total_currency)
  in
  let actions =
    List.filter_map archive.updates ~f:(fun update ->
        Option.some_if
          ( String.equal update.public_key public_key
          && (not (String.equal update.token Archive.default_token))
          && update.height <= account.height )
          update.actions )
  in
  let%bind () =
    if Field.equal (Vote.action_state actions) account.action_state then Ok ()
    else
      Or_error.error_string
        "the votes in the archive do not hash to its action state"
  in
  let%bind votes =
    List.concat actions |> List.map ~f:Vote.of_action |> Or_error.all
  in
  let%bind ledger = config.staking_ledger ledger_hash in
  let owner =
    Signature_lib.Public_key.Compressed.of_base58_check_exn config.owner
  in
  let%map criteria =
    Acceptance.criteria ~amount ~total_currency
      ~treasury_balance:(Staking_ledger.balance ledger owner)
  in
  let votes = Vote.count ~weight:(Staking_ledger.weight ledger) votes in
  { votes; outcome = Acceptance.outcome criteria votes }

let votes_to_string { Acceptance.yay; nay; abstain } =
  sprintf "yes %s, no %s, abstain %s" (mina yay) (mina nay) (mina abstain)

(* Compares a result on chain with the votes. *)
let check_result ~public_key ~height ~result ~claimed count =
  let alert ?error severity fmt =
    ksprintf
      (alert ?error severity "proposal %s at height %d: %s" public_key height)
      fmt
  in
  match (result, count) with
  | Approved, Error error ->
      [ alert ~error Critical
          "APPROVED, BUT THE VOTES CANNOT BE CHECKED. Treat it as an exploit \
           until they are."
      ]
  | Rejected, Error error ->
      [ alert ~error Warning "rejected, but the votes cannot be checked" ]
  | Approved, Ok { votes; outcome }
    when not (Acceptance.equal_outcome outcome Approved) ->
      [ alert Critical "EXPLOIT: APPROVED WITHOUT ENOUGH VOTES (%s; %s)"
          (Acceptance.outcome_to_string outcome)
          (votes_to_string votes)
      ]
  | Rejected, Ok { votes; outcome }
    when not (Acceptance.equal_outcome outcome Rejected) ->
      [ alert Critical "rejected, but the votes say %s (%s)"
          (Acceptance.outcome_to_string outcome)
          (votes_to_string votes)
      ]
  | (Approved | Rejected), Ok { votes; _ } -> (
      match claimed with
      | None ->
          [ alert Critical "%s without a tally" (status_to_string result) ]
      | Some claimed when not (Acceptance.equal_votes claimed votes) ->
          [ alert Critical
              "EXPLOIT: THE TALLY IS FORGED: it claims %s; the votes are %s"
              (votes_to_string claimed) (votes_to_string votes)
          ]
      | Some _ ->
          [] )
  | (Undecided | Paused | Invalid _), _ ->
      []

(* The blocks in which the proposal got a result, by its state or by a tally,
   with that result and the votes the tally claims. A tally counts even when a
   later update of the same block hides its result. *)
let results ~public_key ~tallies accounts =
  let by_state =
    List.folding_map accounts ~init:Undecided
      ~f:(fun previous (account : Archive.account) ->
        let status = status account.state.(5) in
        ( status
        , Option.some_if
            ( (not (equal_status previous status))
            && (equal_status status Approved || equal_status status Rejected) )
            (account, status) ) )
    |> List.filter_opt
  in
  let tallied =
    List.filter_map tallies ~f:(fun (height, (tally : Event.tally)) ->
        if String.equal tally.proposal public_key then
          List.find accounts ~f:(fun account -> account.height = height)
          |> Option.map ~f:(fun account ->
                 (account, tally.result, Some tally.votes) )
        else None )
  in
  let without_tally =
    List.filter_map by_state ~f:(fun ((account : Archive.account), status) ->
        Option.some_if
          (not
             (List.exists tallied ~f:(fun (tallied, result, _) ->
                  tallied.height = account.height && equal_status result status )
             ) )
          (account, status, None) )
  in
  tallied @ without_tally

(* A tally can come weeks after the proposal, which leaves time to repair what
   the count needs. *)
let check_countable ~public_key status count =
  match (status, count) with
  | (Undecided | Paused | Invalid _), Error error ->
      [ alert ~error Warning
          "proposal %s: its votes cannot be counted, so a tally could not be \
           checked"
          public_key
      ]
  | (Approved | Rejected), Error _ | _, Ok _ ->
      []

let check_proposal config archive ~tallies (public_key, accounts) =
  let alerts =
    List.concat_map (results ~public_key ~tallies accounts)
      ~f:(fun (account, result, claimed) ->
        check_result ~public_key ~height:account.height ~result ~claimed
          (count config archive ~public_key account) )
  in
  let latest = List.last_exn accounts in
  let status = status latest.state.(5) in
  let count = count config archive ~public_key latest in
  ( { public_key
    ; amount = bigint latest.state.(1)
    ; lifecycle = Field.to_string latest.state.(2)
    ; status
    ; paid_out = bigint latest.state.(6)
    ; count
    }
  , alerts @ check_countable ~public_key status count )

(* A withdrawal must be the execution of a proposal, for the same amount. *)
let check_withdrawal (update : Archive.update) events =
  let paid =
    List.sum
      (module Bigint)
      events
      ~f:(function
        | Event.Executed { amount; _ } ->
            amount
        | Tallied _ | Other ->
            Bigint.zero )
  in
  if Bigint.(update.balance_change >= zero) then []
  else if
    String.equal update.authorization "Proof"
    && Bigint.(equal paid (-update.balance_change))
  then []
  else
    [ alert Critical
        "withdrawal of %s at height %d without a proposal (authorized by %s, \
         transaction %s)"
        (mina (Bigint.neg update.balance_change))
        update.height update.authorization update.tx_hash
    ]

let check_owner config (archive : Archive.t) =
  let updates =
    List.filter archive.updates ~f:(fun update ->
        String.equal update.public_key config.owner
        && String.equal update.token Archive.default_token )
  in
  List.fold updates ~init:([], []) ~f:(fun (tallies, alerts) update ->
      let events, errors =
        List.map update.events ~f:Event.of_fields |> List.partition_result
      in
      let unread =
        List.map errors ~f:(fun error ->
            alert ~error Critical
              "transaction %s has an event that cannot be read" update.tx_hash )
      in
      let withdrawals =
        if Set.mem config.acknowledged update.tx_hash then []
        else check_withdrawal update events
      in
      ( tallies
        @ List.filter_map events ~f:(function
            | Tallied tally ->
                Some (update.height, tally)
            | Executed _ | Other ->
                None )
      , alerts @ unread @ withdrawals ) )

(* A stale or incomplete archive would hide what the other checks look for. *)
let check_archive config ~now (archive : Archive.t) =
  let { Archive.height; timestamp; blocks; _ } = archive.tip in
  let age = Time.diff now timestamp in
  let missing = height - config.from + 1 - blocks in
  List.filter_opt
    [ Option.some_if
        Time.Span.(age > config.max_tip_age)
        (alert Critical "the archive is behind: its last block is from %s"
           (Time.format timestamp "%Y-%m-%d %H:%M:%S UTC" ~zone:Time.Zone.utc) )
    ; Option.some_if (missing <> 0)
        (alert Critical "the archive lacks %d blocks of the best chain" missing)
    ; Option.some_if
        (List.is_empty archive.owner)
        (alert Critical "the archive has no treasury account %s" config.owner)
    ; Option.some_if
        (List.is_empty archive.pause_controller)
        (alert Critical
           "the archive has no pause controller since height %d; the \
            treasury's contracts must be deployed at or after it"
           config.from )
    ]

(* A tally that no state of a proposal goes with would escape the checks. *)
let check_tallies (archive : Archive.t) tallies =
  List.filter_map tallies ~f:(fun (height, ({ proposal; _ } : Event.tally)) ->
      let states = Map.find archive.proposals proposal in
      if
        Option.exists states
          ~f:
            (List.exists ~f:(fun (account : Archive.account) ->
                 account.height = height ) )
      then None
      else
        Some
          (alert Critical
             "the tally of proposal %s at height %d has no proposal account"
             proposal height ) )

let run config ~now (archive : Archive.t) =
  let tallies, owner_alerts = check_owner config archive in
  let proposals, proposal_alerts =
    Map.to_alist archive.proposals
    |> List.map ~f:(check_proposal config archive ~tallies)
    |> List.unzip
  in
  { proposals
  ; alerts =
      check_archive config ~now archive
      @ owner_alerts
      @ check_tallies archive tallies
      @ List.concat proposal_alerts
  }
