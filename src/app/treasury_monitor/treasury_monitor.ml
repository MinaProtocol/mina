(* treasury_monitor.ml -- the command line of the treasury monitor *)

open Core
open Async
open Treasury_monitor_lib

type settings =
  { archive_uri : Uri.t
  ; from : int
  ; owner : Signature_lib.Public_key.Compressed.t
  ; store : Ledger_store.t
  ; config :
         staking_ledger:(Mina_base.Ledger_hash.t -> Staking_ledger.t Or_error.t)
      -> Audit.config
  ; duration : int
  }

let settings =
  let%map_open.Command archive_uri =
    flag "--archive-uri" (required string)
      ~doc:"URI Archive database, postgres://user:password@host:port/db"
  and owner =
    flag "--treasury-owner" (required string)
      ~doc:"PUBLICKEY Address of the treasury owner contract"
  and from =
    flag "--from-height" (required int)
      ~doc:"HEIGHT First block with a contract of the treasury"
  and dir =
    flag "--staking-ledgers" (required string)
      ~doc:"DIR Exported staking ledgers, each named <ledger hash>.json"
  and fetch =
    flag "--fetch-staking-ledgers" no_arg
      ~doc:
        " Download a missing staking ledger of mainnet from the public bucket \
         mina-staking-ledgers"
  and duration =
    flag "--period-duration"
      (optional_with_default 7140 int)
      ~doc:"SLOTS Length of a lifecycle period (default: 7140)"
  and max_tip_age =
    flag "--max-tip-age"
      (optional_with_default 30 int)
      ~doc:"MINUTES Alert when the last block is older (default: 30)"
  and acknowledged =
    flag "--acknowledge" (listed string)
      ~doc:"HASH Transaction whose withdrawal is known and needs no alert"
  in
  let (module Constants) = Genesis_constants.profiled () in
  { archive_uri = Uri.of_string archive_uri
  ; from
  ; owner = Signature_lib.Public_key.Compressed.of_base58_check_exn owner
  ; store =
      Ledger_store.create ~depth:Constants.constraint_constants.ledger_depth
        ~dir ~fetch
  ; duration
  ; config =
      (fun ~staking_ledger ->
        { Audit.from
        ; owner
        ; max_tip_age = Time.Span.of_int_sec (60 * max_tip_age)
        ; acknowledged = String.Set.of_list acknowledged
        ; staking_ledger
        } )
  }

(* A transaction, so that every query sees the same chain. *)
let snapshot { archive_uri; from; owner; _ } =
  Deferred.Or_error.try_with_join ~here:[%here] (fun () ->
      let%bind result =
        let open Deferred.Result.Let_syntax in
        let%bind (module Conn) = Mina_caqti.connect archive_uri in
        Monitor.protect ~here:[%here] ~finally:Conn.disconnect (fun () ->
            let%bind () = Conn.start () in
            let%bind () =
              Conn.exec
                (Mina_caqti.exec_req Caqti_type.unit
                   "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY" )
                ()
            in
            let%bind archive = Archive.load (module Conn) ~from ~owner in
            let%map () = Conn.commit () in
            archive )
      in
      return
        (Result.map_error result ~f:(fun error ->
             Error.of_string (Caqti_error.show error) ) ) )

let run settings =
  let%bind.Deferred.Or_error archive = snapshot settings in
  let now = Time.now () in
  let%map staking_ledger =
    Ledger_store.find_all settings.store (Audit.ledger_hashes archive)
  in
  Ok (archive, Audit.run (settings.config ~staking_ledger) ~now archive)

let status =
  Command.async
    ~summary:
      "Print the state of the treasury; exits with 2 when there is an alert \
       and 1 when the check fails"
    (let%map_open.Command settings = settings in
     fun () ->
       match%bind run settings with
       | Error error ->
           eprintf "The check failed: %s\n" (Error.to_string_hum error) ;
           exit 1
       | Ok (archive, audit) ->
           let alerts =
             match audit.alerts with
             | [] ->
                 [ "Alerts:               none" ]
             | alerts ->
                 List.map alerts ~f:Report.alert
           in
           List.iter ~f:print_endline
             ( Report.tip archive.tip
               :: Report.state ~duration:settings.duration archive audit
             @ alerts ) ;
           if List.is_empty audit.alerts then return () else exit 2 )

(* Prints each alert once, when it appears, and again when it is gone. A failed
   check does not end the alerts that were known before. *)
let watch =
  Command.async ~summary:"Check the treasury again and again"
    (let%map_open.Command settings = settings
     and interval =
       flag "--interval"
         (optional_with_default 60 int)
         ~doc:"SECONDS Time between two checks (default: 60)"
     and ntfy =
       flag "--ntfy" (optional string)
         ~doc:
           "URL Topic of an ntfy server that gets each alert when it starts \
            and when it is over, https://ntfy.sh/<topic>"
     in
     let log line =
       printf "%s %s\n"
         (Time.format (Time.now ()) "%Y-%m-%dT%H:%M:%SZ" ~zone:Time.Zone.utc)
         line
     in
     let notifier = Option.map ntfy ~f:(fun url -> Notify.create ~url) in
     let notify alerts =
       match notifier with
       | None ->
           return ()
       | Some notifier -> (
           match%map Notify.update notifier alerts with
           | Ok () ->
               ()
           | Error error ->
               log
                 ("Cannot notify, will try again: " ^ Error.to_string_hum error)
           )
     in
     let rec loop ~state ~known ~alerts =
       let%bind state, known, failure =
         match%map run settings with
         | Error error ->
             (state, known, [ Audit.alert ~error Critical "the check failed" ])
         | Ok (archive, audit) ->
             let current =
               Report.state ~duration:settings.duration archive audit
             in
             if not (List.equal String.equal state current) then
               log (String.concat ~sep:"\n" ("State:" :: current)) ;
             (current, audit.alerts, [])
       in
       let alerts_now = failure @ known in
       let current = String.Set.of_list (List.map alerts_now ~f:Report.alert) in
       Set.iter (Set.diff current alerts) ~f:log ;
       Set.iter (Set.diff alerts current) ~f:(fun alert ->
           log ("Over: " ^ alert) ) ;
       let%bind () = notify alerts_now in
       let%bind () = after (Time.Span.of_int_sec interval) in
       loop ~state ~known ~alerts:current
     in
     fun () -> loop ~state:[] ~known:[] ~alerts:String.Set.empty )

let () =
  Command.run
    (Command.group ~summary:"Monitor the Mina treasury contracts"
       [ ("status", status); ("watch", watch) ] )
