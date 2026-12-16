open Bench_stats

let floats = Alcotest.(option (float 0.))

let test_percentile () =
  let s = sorted [ 5.; 1.; 4.; 2.; 3. ] in
  Alcotest.check floats "p50" (Some 3.) (percentile s 0.5) ;
  Alcotest.check floats "p95" (Some 5.) (percentile s 0.95) ;
  Alcotest.check floats "p0" (Some 1.) (percentile s 0.) ;
  Alcotest.check floats "no sample" None (percentile [||] 0.95)

let test_median () =
  Alcotest.check floats "odd" (Some 2.) (median (sorted [ 3.; 1.; 2. ])) ;
  Alcotest.check floats "even" (Some 2.5) (median (sorted [ 4.; 1.; 2.; 3. ])) ;
  Alcotest.check floats "no sample" None (median [||])

let test_max () =
  Alcotest.check floats "max" (Some 4.) (max (sorted [ 4.; 1.; 2.; 3. ])) ;
  Alcotest.check floats "no sample" None (max [||])

let () =
  Alcotest.run "bench_stats"
    [ ( "stats"
      , [ Alcotest.test_case "percentile" `Quick test_percentile
        ; Alcotest.test_case "median" `Quick test_median
        ; Alcotest.test_case "max" `Quick test_max
        ] )
    ]
