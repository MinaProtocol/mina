open Core
open Rosetta_load

let now = Time.of_span_since_epoch (Time.Span.of_hr 1000.)

let status ?(stage = "Synced") ?timestamp () =
  let timestamp =
    Option.value_map timestamp ~default:[] ~f:(fun age ->
        let t = Time.sub now age in
        [ ( "current_block_timestamp"
          , `Int (Float.to_int (Time.Span.to_ms (Time.to_span_since_epoch t)))
          )
        ] )
  in
  `Assoc ([ ("sync_status", `Assoc [ ("stage", `String stage) ]) ] @ timestamp)

let is_ok = function Ok _ -> true | Error _ -> false

let test_sync_recent () =
  Alcotest.(check bool)
    "synced, 10 min old" true
    (is_ok (Sync.check ~now (status ~timestamp:(Time.Span.of_min 10.) ())))

let test_sync_old_tip () =
  Alcotest.(check bool)
    "synced, 5 h old" false
    (is_ok (Sync.check ~now (status ~timestamp:(Time.Span.of_hr 5.) ())))

let test_sync_not_synced () =
  Alcotest.(check bool)
    "catchup" false
    (is_ok
       (Sync.check ~now
          (status ~stage:"Catchup" ~timestamp:(Time.Span.of_min 1.) ()) ) )

let test_sync_no_timestamp () =
  Alcotest.(check bool)
    "no timestamp" false
    (is_ok (Sync.check ~now (status ())))

let test_vm_rss () =
  let status =
    "Name:\tmina-rosetta\nVmPeak:\t  999 kB\nVmRSS:\t    2048 kB\nThreads:\t4\n"
  in
  Alcotest.(check (option (float 0.)))
    "VmRSS" (Some 2.) (Memory.vm_rss_mib status) ;
  Alcotest.(check (option (float 0.)))
    "kernel thread" None
    (Memory.vm_rss_mib "Name:\tkthreadd\nThreads:\t1\n")

let test_parse_item () =
  Alcotest.(check (pair string string))
    "item"
    ("rosetta", "mina-rosetta")
    (Memory.parse_item "rosetta=mina-rosetta") ;
  Alcotest.check_raises "no process"
    (Failure {|--memory: "rosetta=" is not REPORT=PROCESS|}) (fun () ->
      ignore (Memory.parse_item "rosetta=" : string * string) )

let test_record () =
  let stats : Memory.stats =
    { max = 100.5; p95 = 90.; p99 = 99.; median = Float.nan }
  in
  Alcotest.(check (option string))
    "record"
    (Some
       {|[{"measurement":"m","tags":{"network":"devnet"},"fields":{"rosetta_max_mib":100.5,"rosetta_p95_mib":90.0}}]|}
    )
    (Option.map ~f:Yojson.Safe.to_string
       (Memory.record ~measurement:"m"
          ~tags:[ ("network", "devnet") ]
          [ ("rosetta", stats) ] ) ) ;
  Alcotest.(check (option string))
    "no sample" None
    (Option.map ~f:Yojson.Safe.to_string
       (Memory.record ~measurement:"m" ~tags:[]
          [ ( "rosetta"
            , { max = Float.nan
              ; p95 = Float.nan
              ; p99 = Float.nan
              ; median = Float.nan
              } )
          ] ) )

let () =
  Alcotest.run "rosetta_load"
    [ ( "sync"
      , [ Alcotest.test_case "recent tip" `Quick test_sync_recent
        ; Alcotest.test_case "old tip" `Quick test_sync_old_tip
        ; Alcotest.test_case "not synced" `Quick test_sync_not_synced
        ; Alcotest.test_case "no timestamp" `Quick test_sync_no_timestamp
        ] )
    ; ( "memory"
      , [ Alcotest.test_case "VmRSS" `Quick test_vm_rss
        ; Alcotest.test_case "--memory item" `Quick test_parse_item
        ; Alcotest.test_case "generic-json record" `Quick test_record
        ] )
    ]
