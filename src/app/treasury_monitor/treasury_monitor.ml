(* treasury_monitor.ml -- the command line of the treasury monitor *)

open Core
open Async
open Treasury_monitor_lib

type settings =
  { archive_uri : Uri.t
  ; config : Audit.config
  ; owner : Signature_lib.Public_key.Compressed.t
  ; duration : int
  }

(* A verified ledger is kept: hashing one takes about a minute. An error is
   not, so that a file added later is found. *)
let staking_ledger ~dir =
  let verified = Mina_base.Ledger_hash.Table.create () in
  let (module Constants) = Genesis_constants.profiled () in
  let depth = Constants.constraint_constants.ledger_depth in
  fun hash ->
    match Hashtbl.find verified hash with
    | Some ledger ->
        Ok ledger
    | None ->
        let ledger = Staking_ledger.load ~depth ~dir hash in
        Result.iter ledger ~f:(fun data -> Hashtbl.set verified ~key:hash ~data) ;
        ledger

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
  { archive_uri = Uri.of_string archive_uri
  ; owner = Signature_lib.Public_key.Compressed.of_base58_check_exn owner
  ; duration
  ; config =
      { from
      ; owner
      ; max_tip_age = Time.Span.of_int_sec (60 * max_tip_age)
      ; acknowledged = String.Set.of_list acknowledged
      ; staking_ledger = staking_ledger ~dir
      }
  }

(* A transaction, so that every query sees the same chain. *)
let snapshot { archive_uri; config; owner; _ } =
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
            let%bind archive =
              Archive.load (module Conn) ~from:config.from ~owner
            in
            let%map () = Conn.commit () in
            archive )
      in
      return
        (Result.map_error result ~f:(fun error ->
             Error.of_string (Caqti_error.show error) ) ) )

let run settings =
  let%map.Deferred.Or_error archive = snapshot settings in
  let audit = Audit.run settings.config ~now:(Time.now ()) archive in
  (archive, audit)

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

(* Prints each alert once, when it appears, and again when it is gone. *)
let watch =
  Command.async ~summary:"Check the treasury again and again"
    (let%map_open.Command settings = settings
     and interval =
       flag "--interval"
         (optional_with_default 60 int)
         ~doc:"SECONDS Time between two checks (default: 60)"
     in
     let log line =
       printf "%s %s\n"
         (Time.format (Time.now ()) "%Y-%m-%dT%H:%M:%SZ" ~zone:Time.Zone.utc)
         line
     in
     let rec loop ~state ~alerts =
       let%bind state, current =
         match%map run settings with
         | Error error ->
             ( state
             , String.Set.singleton
                 ("CRITICAL: the check failed: " ^ Error.to_string_hum error) )
         | Ok (archive, audit) ->
             let current =
               Report.state ~duration:settings.duration archive audit
             in
             if not (List.equal String.equal state current) then
               log (String.concat ~sep:"\n" ("State:" :: current)) ;
             ( current
             , String.Set.of_list (List.map audit.alerts ~f:Report.alert) )
       in
       Set.iter (Set.diff current alerts) ~f:log ;
       Set.iter (Set.diff alerts current) ~f:(fun alert ->
           log ("Over: " ^ alert) ) ;
       let%bind () = after (Time.Span.of_int_sec interval) in
       loop ~state ~alerts:current
     in
     fun () -> loop ~state:[] ~alerts:String.Set.empty )

let () =
  Command.run
    (Command.group ~summary:"Monitor the Mina treasury contracts"
       [ ("status", status); ("watch", watch) ] )
