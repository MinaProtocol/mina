(* report.ml -- the state of the treasury as text *)

open Core
open Mina_base

let slot_duration = Time.Span.of_sec 90.

let lifecycle ~duration (archive : Archive.t) =
  match List.last archive.owner with
  | None ->
      "unknown"
  | Some owner -> (
      let start =
        Snark_params.Tick.Field.to_string owner.state.(0) |> Int.of_string
      in
      let slot = archive.tip.slot in
      match Audit.period ~start ~duration ~slot with
      | None ->
          let wait =
            Time.Span.scale slot_duration (Float.of_int (start - slot))
          in
          sprintf "starts at slot %d, %s UTC" start
            (Time.format
               (Time.add archive.tip.timestamp wait)
               "%Y-%m-%d %H:%M" ~zone:Time.Zone.utc )
      | Some (lifecycle, period) ->
          sprintf "%d, %s period" lifecycle (Audit.period_to_string period) )

let proposal (proposal : Audit.proposal) =
  let votes, now =
    match proposal.count with
    | Ok { votes; outcome } ->
        (Audit.votes_to_string votes, Acceptance.outcome_to_string outcome)
    | Error error ->
        ("cannot be counted: " ^ Error.to_string_hum error, "unknown")
  in
  [ sprintf "Proposal %s" proposal.public_key
  ; sprintf "  Amount:             %s (paid out: %s)"
      (Audit.mina proposal.amount)
      (Audit.mina proposal.paid_out)
  ; sprintf "  Lifecycle:          %s" proposal.lifecycle
  ; sprintf "  Status:             %s" (Audit.status_to_string proposal.status)
  ; sprintf "  Votes:              %s" votes
  ; sprintf "  Result by our count: %s" now
  ]

let severity = function Audit.Warning -> "WARNING" | Critical -> "CRITICAL"

let alert (alert : Audit.alert) =
  sprintf "%s: %s%s" (severity alert.severity) alert.message
    (Option.value_map alert.error ~default:"" ~f:(fun error ->
         sprintf " (%s)" (Error.to_string_hum error) ) )

let tip { Archive.height; slot; timestamp; _ } =
  sprintf "Tip:                  height %d, slot %d, %s" height slot
    (Time.format timestamp "%Y-%m-%d %H:%M:%S UTC" ~zone:Time.Zone.utc)

let state ~duration (archive : Archive.t) (audit : Audit.t) =
  let balance =
    match List.last archive.owner with
    | Some owner ->
        Audit.mina owner.balance
    | None ->
        "unknown"
  in
  let paused =
    match List.last archive.pause_controller with
    | None ->
        "unknown"
    | Some account ->
        if Snark_params.Tick.Field.(equal account.state.(1) zero) then "no"
        else "YES"
  in
  let staking_ledger =
    match List.last archive.staking_ledgers with
    | Some (hash, _) ->
        Ledger_hash.to_base58_check hash
    | None ->
        "unknown"
  in
  [ sprintf "Balance:              %s" balance
  ; sprintf "Paused:               %s" paused
  ; sprintf "Lifecycle:            %s" (lifecycle ~duration archive)
  ; sprintf "Staking ledger:       %s" staking_ledger
  ; sprintf "Proposals:            %d" (List.length audit.proposals)
  ]
  @ List.concat_map audit.proposals ~f:proposal
