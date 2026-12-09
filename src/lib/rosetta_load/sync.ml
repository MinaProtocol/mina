(* Wait until the Rosetta under test serves a synced and recent chain, before
   a sanity or load run.

   Synced means two things in the [/network/status] answer:
   - [sync_status.stage] is "Synced": the daemon behind Rosetta is synced.
   - [current_block_timestamp] is less than [max_tip_age] old. Rosetta takes
     this value from the newest block in the archive, so the condition also
     makes sure that the archive has caught up (for example after an archive
     dump restore). A daemon can also say "Synced" while it serves an old
     best tip; this condition stops that case too. The bound is 4 h (80 slots
     at 3 min). *)

open Core
open Async

let max_tip_age = Time.Span.of_hr 4.

(* [Ok age] when [json] is a synced [/network/status] answer whose newest
   block is [age] old at [now]; [Error reason] when it is not synced yet. *)
let check ~now json =
  let open Result.Let_syntax in
  let%bind () = Endpoint.check_sync_status json ~require_synced:true in
  let%bind ms =
    match Endpoint.path json [ "current_block_timestamp" ] with
    | Some (`Int ms) ->
        Ok ms
    | _ ->
        Error "current_block_timestamp missing"
  in
  let age =
    Time.diff now (Time.of_span_since_epoch (Time.Span.of_ms (Float.of_int ms)))
  in
  if Time.Span.( < ) age max_tip_age then Ok age
  else
    Error
      (sprintf "synced, but the newest archive block is %s old"
         (Time.Span.to_string_hum age) )

(* Ask every [interval] until [check] passes or [timeout] ends. [abort] is
   asked before each try; [Some reason] stops the wait with that error, for
   example when a process under test has exited. *)
let wait ?(interval = Time.Span.of_sec 30.) ?(abort = fun () -> None) client
    ~timeout =
  let deadline = Time.add (Time.now ()) timeout in
  let rec loop () =
    match abort () with
    | Some reason ->
        Deferred.Or_error.error_string reason
    | None -> (
        let%bind response = Endpoint.request client Network_status ~arg:"" in
        let result =
          match response with
          | Ok json ->
              check ~now:(Time.now ()) json
          | Error e ->
              Error (Error.to_string_hum e)
        in
        match result with
        | Ok age ->
            Progress.printf "sync: synced, newest block %s old"
              (Time.Span.to_string_hum age) ;
            Deferred.Or_error.return ()
        | Error reason ->
            if Time.( > ) (Time.now ()) deadline then
              Deferred.Or_error.errorf "not synced after %s: %s"
                (Time.Span.to_string_hum timeout)
                reason
            else (
              Progress.printf "sync: not yet (%s)" reason ;
              let%bind () = after interval in
              loop () ) )
  in
  loop ()

(* The [--wait-for-sync] flag of every tool that waits; [None] when the tool
   must not wait. *)
let param =
  let%map_open.Command seconds =
    flag "--wait-for-sync" (optional int)
      ~doc:
        "SECONDS wait up to this long for a synced Rosetta with a recent \
         archive (default: do not wait)"
  in
  Option.map seconds ~f:(fun s -> Time.Span.of_sec (Float.of_int s))
