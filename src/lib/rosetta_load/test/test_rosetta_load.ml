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

let () =
  Alcotest.run "rosetta_load"
    [ ( "sync"
      , [ Alcotest.test_case "recent tip" `Quick test_sync_recent
        ; Alcotest.test_case "old tip" `Quick test_sync_old_tip
        ; Alcotest.test_case "not synced" `Quick test_sync_not_synced
        ; Alcotest.test_case "no timestamp" `Quick test_sync_no_timestamp
        ] )
    ]
