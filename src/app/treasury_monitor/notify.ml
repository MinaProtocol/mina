(* notify.ml -- sends alerts to a topic of an ntfy server (https://ntfy.sh).
   It sends the text of an alert, but not its error, which can name files and
   hosts of this machine. *)

open Core
open Async

type event = Started | Over [@@deriving equal, sexp_of]

(* [sent] has the severity of each alert that the topic knows, by its text. *)
type t = { url : string; mutable sent : Audit.severity String.Map.t }

let create ~url = { url; sent = String.Map.empty }

(* What the topic must hear, critical alerts first *)
let changes ~sent (alerts : Audit.alert list) =
  let current =
    List.map alerts ~f:(fun { message; severity; _ } -> (message, severity))
    |> String.Map.of_alist_reduce ~f:(fun first _ -> first)
  in
  let started, over =
    Map.symmetric_diff sent current ~data_equal:Audit.equal_severity
    |> Sequence.to_list
    |> List.partition_map ~f:(function
         | message, (`Right severity | `Unequal (_, severity)) ->
             First (Started, severity, message)
         | message, `Left severity ->
             Second (Over, severity, message) )
  in
  let critical, warning =
    List.partition_tf started ~f:(fun (_, severity, _) ->
        Audit.equal_severity severity Critical )
  in
  critical @ warning @ over

let send t (event, severity, message) =
  let title, priority, tag =
    match (event, severity) with
    | Started, Audit.Critical ->
        ("CRITICAL: Mina treasury", "urgent", "rotating_light")
    | Started, Warning ->
        ("Warning: Mina treasury", "high", "warning")
    | Over, _ ->
        ("Over: Mina treasury", "default", "white_check_mark")
  in
  Curl.run ~stdin:message
    [ "--max-time"
    ; "30"
    ; "--header"
    ; "Title: " ^ title
    ; "--header"
    ; "Priority: " ^ priority
    ; "--header"
    ; "Tags: " ^ tag
    ; "--data-binary"
    ; "@-"
    ; t.url
    ]
  |> Deferred.Or_error.ignore_m

(* Stops at the first failure. What was not sent is still a change at the next
   update. *)
let update t alerts =
  Deferred.Or_error.List.iter ~how:`Sequential (changes ~sent:t.sent alerts)
    ~f:(fun ((event, severity, message) as change) ->
      let%map.Deferred.Or_error () = send t change in
      t.sent <-
        ( match event with
        | Started ->
            Map.set t.sent ~key:message ~data:severity
        | Over ->
            Map.remove t.sent message ) )
