(* Open-loop load: each endpoint gets requests at a fixed rate whether or not
   earlier ones have answered, so a slow server shows up as latency instead of
   as a lower request rate. [max_in_flight] bounds the requests outstanding at
   once; a request that waits for a slot still counts that wait as latency. *)

open Core
open Async

module Config = struct
  type t =
    { duration : Time.Span.t
    ; rates : (Endpoint.t * float) list  (** requests per second *)
    ; p95_limits_ms : (Endpoint.t * float) list
    ; max_in_flight : int
    ; sample_size : int
    }

  (* One call every 10, 10, 2, 1, 2 and 1 s. Well under what one rosetta
     serves: a search takes ~1 s of postgres time, and at ~20 requests/s the
     queue grows without bound, so latency would measure the queue instead of
     rosetta. *)
  let default_rates : (Endpoint.t * float) list =
    [ (Network_status, 0.1)
    ; (Network_options, 0.1)
    ; (Block, 0.5)
    ; (Account_balance, 1.)
    ; (Payment_transaction, 0.5)
    ; (Zkapp_transaction, 1.)
    ]

  (* About 3x the p95 of a local devnet run at [default_rates] (status 177,
     options 82, block 201, balance 123, payment search 3010, zkApp search
     3308 ms). A search by hash scans every canonical block, so it sits in
     seconds even unloaded. *)
  let default_p95_limits_ms : (Endpoint.t * float) list =
    [ (Network_status, 1000.)
    ; (Network_options, 1000.)
    ; (Block, 1000.)
    ; (Account_balance, 1000.)
    ; (Payment_transaction, 10000.)
    ; (Zkapp_transaction, 10000.)
    ]

  (* "block=2.5,account_balance=10" -> overrides on top of [defaults] *)
  let parse_overrides ~defaults s =
    String.split s ~on:','
    |> List.filter ~f:(Fn.non String.is_empty)
    |> List.fold ~init:defaults ~f:(fun acc kv ->
           match String.lsplit2 kv ~on:'=' with
           | Some (k, v) ->
               List.Assoc.add acc ~equal:Endpoint.equal (Endpoint.of_name k)
                 (Float.of_string v)
           | None ->
               failwithf "expected endpoint=value, got %s" kv () )
end

module Stats = struct
  type t =
    { mutable fired : int  (** requests sent *)
    ; mutable latencies_ms : float list
    ; mutable ok : int
    ; mutable errors : int
    ; mutable first_errors : string list  (** at most [max_kept_errors] *)
    }

  let max_kept_errors = 5

  let create () =
    { fired = 0; latencies_ms = []; ok = 0; errors = 0; first_errors = [] }

  let record t (outcome : Endpoint.outcome) =
    Option.iter outcome.latency ~f:(fun span ->
        t.latencies_ms <- Time_ns.Span.to_ms span :: t.latencies_ms ) ;
    match outcome.result with
    | Ok () ->
        t.ok <- t.ok + 1
    | Error msg ->
        t.errors <- t.errors + 1 ;
        if List.length t.first_errors < max_kept_errors then
          t.first_errors <- msg :: t.first_errors
end

(* Latencies are [nan] when no request came back with one. *)
type summary =
  { fired : int
  ; requests : int  (** answered or failed; [fired - requests] never ended *)
  ; errors : int
  ; samples : int  (** latency samples *)
  ; rps : float
  ; p50 : float
  ; p95 : float
  ; p99 : float
  ; max : float
  }

let summarize (stats : Stats.t) ~elapsed_s =
  let module S = Bench_stats in
  let sorted = S.sorted stats.latencies_ms in
  let or_nan = Option.value ~default:Float.nan in
  let requests = stats.ok + stats.errors in
  { fired = stats.fired
  ; requests
  ; errors = stats.errors
  ; samples = Array.length sorted
  ; rps = Float.of_int requests /. elapsed_s
  ; p50 = or_nan (S.percentile sorted 0.50)
  ; p95 = or_nan (S.percentile sorted 0.95)
  ; p99 = or_nan (S.percentile sorted 0.99)
  ; max = or_nan (S.max sorted)
  }

(* Request arguments per endpoint, sampled from the archive. An endpoint with
   nothing to ask about (a young devnet archive can have no zkApp command yet)
   is a setup failure, not a pass. *)
module Samples = struct
  type t = (Endpoint.t * string array) list

  let fetch ~db ~(config : Config.t) : t Deferred.Or_error.t =
    let open Deferred.Or_error.Let_syntax in
    let%bind samples =
      Deferred.Or_error.List.map config.rates ~f:(fun (endpoint, _) ->
          let%map args = Sql.sample db endpoint ~limit:config.sample_size in
          (endpoint, Array.of_list args) )
    in
    List.iter samples ~f:(fun (endpoint, args) ->
        Progress.printf "load: %d %s samples" (Array.length args)
          (Endpoint.name endpoint) ) ;
    match List.find samples ~f:(fun (_, args) -> Array.is_empty args) with
    | Some (endpoint, _) ->
        Deferred.Or_error.errorf "load: archive has no %s to query"
          (Endpoint.name endpoint)
    | None ->
        return samples
end

(* Fires each endpoint's requests at its rate until [config.duration] is up,
   with at most [config.max_in_flight] outstanding, and returns what each
   endpoint recorded. Every 10 s it logs progress and calls [on_tick]. *)
module Open_loop = struct
  let run ~(config : Config.t) ~client ~(samples : Samples.t) ~on_tick =
    let stats =
      List.map config.rates ~f:(fun (endpoint, _) ->
          (endpoint, Stats.create ()) )
    in
    let stats_of endpoint =
      List.Assoc.find_exn stats ~equal:Endpoint.equal endpoint
    in
    let throttle =
      Throttle.create ~continue_on_error:true
        ~max_concurrent_jobs:config.max_in_flight
    in
    let outstanding = ref [] in
    let fire endpoint args =
      let arg = args.(Random.int (Array.length args)) in
      let queued_at = Time_ns.now () in
      let endpoint_stats = stats_of endpoint in
      endpoint_stats.fired <- endpoint_stats.fired + 1 ;
      let request =
        let%map outcome =
          Throttle.enqueue throttle (fun () ->
              Endpoint.call ~require_synced:false client endpoint ~arg )
        in
        (* latency from when the request was due, not from when a slot freed
           up *)
        let latency =
          Option.map outcome.latency ~f:(fun _ ->
              Time_ns.diff (Time_ns.now ()) queued_at )
        in
        Stats.record endpoint_stats { outcome with latency }
      in
      outstanding := request :: !outstanding
    in
    let start = Time.now () in
    let stop_at = Time.add start config.duration in
    let driver (endpoint, rate) =
      let args = List.Assoc.find_exn samples ~equal:Endpoint.equal endpoint in
      let interval = Time.Span.of_sec (1. /. rate) in
      let rec loop next =
        if Time.( >= ) next stop_at then return ()
        else (
          fire endpoint args ;
          let next = Time.add next interval in
          let%bind () = at next in
          loop next )
      in
      loop start
    in
    Clock.every' ~stop:(at stop_at) (Time.Span.of_sec 10.) (fun () ->
        let requests, errors =
          List.fold stats ~init:(0, 0) ~f:(fun (r, e) (_, s) ->
              (r + s.Stats.ok + s.errors, e + s.errors) )
        in
        Progress.printf "load: %d requests, %d errors, %d in flight" requests
          errors
          (Throttle.num_jobs_running throttle) ;
        on_tick () ) ;
    let%bind () = Deferred.List.iter ~how:`Parallel config.rates ~f:driver in
    (* Let the requests still out come back before the run is scored; one that
       never does is a failure in [Verdict]. *)
    let%map () =
      Clock.with_timeout (Time.Span.of_sec 60.) (Deferred.all_unit !outstanding)
      >>| ignore
    in
    stats
end

(* What fails a run: any wrong answer, a request that never ended, a p95
   above the endpoint's limit, and a driver that sent fewer requests than its
   rate asks for. [missed_fraction] allows for the first and last interval of
   the run and for scheduling jitter; a driver further behind than that means
   the test process, not rosetta, set the pace. *)
module Verdict = struct
  let missed_fraction = 0.05

  let failures ~(config : Config.t) ~stats ~summaries =
    List.concat_map summaries ~f:(fun (endpoint, summary) ->
        let s = List.Assoc.find_exn stats ~equal:Endpoint.equal endpoint in
        let unfinished =
          let n = summary.fired - summary.requests in
          if n > 0 then
            [ sprintf "%s: %d of %d requests never ended"
                (Endpoint.name endpoint) n summary.fired
            ]
          else []
        in
        let missed =
          let rate =
            List.Assoc.find_exn config.rates ~equal:Endpoint.equal endpoint
          in
          let expected = rate *. Time.Span.to_sec config.duration in
          if Float.(of_int summary.fired < expected *. (1. -. missed_fraction))
          then
            [ sprintf "%s: sent %d requests, %.0f expected at %.2f/s"
                (Endpoint.name endpoint) summary.fired expected rate
            ]
          else []
        in
        let errors =
          if summary.errors > 0 then
            [ sprintf "%s: %d of %d requests failed, e.g. %s"
                (Endpoint.name endpoint) summary.errors summary.requests
                (String.concat ~sep:" | " (List.rev s.Stats.first_errors))
            ]
          else []
        in
        let latency =
          match
            List.Assoc.find config.p95_limits_ms ~equal:Endpoint.equal endpoint
          with
          | Some limit when Float.( > ) summary.p95 limit ->
              [ sprintf "%s: p95 %.0f ms is above the %.0f ms limit"
                  (Endpoint.name endpoint) summary.p95 limit
              ]
          | _ ->
              []
        in
        unfinished @ missed @ errors @ latency )
end

type result =
  { summaries : (Endpoint.t * summary) list
  ; memory : (string * Memory.stats) list
  ; failures : string list
  }

let run ~(config : Config.t) ~client ~db ~memory =
  let open Deferred.Or_error.Let_syntax in
  let%bind samples = Samples.fetch ~db ~config in
  let%map stats =
    Deferred.ok
      (Open_loop.run ~config ~client ~samples ~on_tick:(fun () ->
           Memory.sample memory ) )
  in
  let elapsed_s = Time.Span.to_sec config.duration in
  let summaries =
    List.map stats ~f:(fun (endpoint, s) -> (endpoint, summarize s ~elapsed_s))
  in
  { summaries
  ; memory = Memory.stats memory
  ; failures = Verdict.failures ~config ~stats ~summaries
  }

let print_report result =
  printf "\n%-20s %8s %7s %7s %9s %9s %9s %9s\n" "endpoint" "requests" "errors"
    "rps" "p50 ms" "p95 ms" "p99 ms" "max ms" ;
  List.iter result.summaries ~f:(fun (endpoint, s) ->
      printf "%-20s %8d %7d %7.2f %9.1f %9.1f %9.1f %9.1f\n"
        (Endpoint.name endpoint) s.requests s.errors s.rps s.p50 s.p95 s.p99
        s.max ) ;
  printf "\n%-20s %9s %9s %9s %9s\n" "process" "max MiB" "p95 MiB" "p99 MiB"
    "median" ;
  List.iter result.memory ~f:(fun (name, (m : Memory.stats)) ->
      printf "%-20s %9.1f %9.1f %9.1f %9.1f\n" name m.max m.p95 m.p99 m.median ) ;
  printf "\n%!"

(* One InfluxDB point, sent to the bench database by
   buildkite/scripts/bench/send.sh. The memory field names are the ones the
   bench dashboards query. A latency or memory value with no sample is left
   out of the point; [<endpoint>_samples] says how many there were. [None]
   when the run measured nothing at all. *)
let influx_point result ~network ~branch ~commit =
  let open Influxdb_line_protocol in
  let latency_fields =
    List.concat_map result.summaries ~f:(fun (endpoint, s) ->
        let n = Endpoint.name endpoint in
        [ (n ^ "_p50_ms", Field.Float s.p50)
        ; (n ^ "_p95_ms", Float s.p95)
        ; (n ^ "_p99_ms", Float s.p99)
        ; (n ^ "_rps", Float s.rps)
        ; (n ^ "_errors", Int s.errors)
        ; (n ^ "_samples", Int s.samples)
        ] )
  in
  let memory_fields =
    List.concat_map result.memory ~f:(fun (name, (m : Memory.stats)) ->
        [ (name ^ "_max", Field.Float m.max)
        ; (name ^ "_p95", Float m.p95)
        ; (name ^ "_p99", Float m.p99)
        ; (name ^ "_median", Float m.median)
        ] )
  in
  (* Line protocol has no NaN or infinity: a value with no sample is NaN. *)
  let fields =
    List.filter (memory_fields @ latency_fields) ~f:(function
      | _, Field.Float f ->
          Float.is_finite f
      | _, Int _ ->
          true )
  in
  let tags =
    List.filter
      [ ("network", Network.to_string network)
      ; ("branch", branch)
      ; ("commit", commit)
      ]
      ~f:(fun (_, value) -> not (String.is_empty value))
  in
  Option.some_if
    (not (List.is_empty fields))
    (create ~tags ~measurement:"rosetta_load_test" fields)

(* The load flags of every tool that runs a load; [None] when
   [--load-duration 0] turns the load run off. *)
let param =
  let%map_open.Command load_duration =
    flag "--load-duration"
      (optional_with_default 600 int)
      ~doc:"SECONDS 0 skips the load run"
  and rates =
    flag "--load-rates"
      (optional_with_default "" string)
      ~doc:
        "ENDPOINT=RPS,... override requests per second (defaults: \
         network_status=0.1,network_options=0.1,block=0.5,account_balance=1,payment_transaction=0.5,zkapp_transaction=1)"
  and p95_limits =
    flag "--p95-limits"
      (optional_with_default "" string)
      ~doc:"ENDPOINT=MS,... override p95 latency limits"
  and max_in_flight =
    flag "--max-in-flight"
      (optional_with_default 32 int)
      ~doc:"N requests outstanding at once"
  in
  if load_duration = 0 then None
  else
    Some
      { Config.duration = Time.Span.of_int_sec load_duration
      ; rates = Config.parse_overrides ~defaults:Config.default_rates rates
      ; p95_limits_ms =
          Config.parse_overrides ~defaults:Config.default_p95_limits_ms
            p95_limits
      ; max_in_flight
      ; sample_size = 100
      }

module Perf_output = struct
  type t =
    { file : string
    ; memory_file : string option
    ; branch : string
    ; commit : string
    }

  let param =
    let%map_open.Command file =
      flag "--perf-output-file"
        (optional_with_default "rosetta.perf" string)
        ~doc:"FILE InfluxDB line for the bench database"
    and memory_file =
      flag "--memory-output-file" (optional string)
        ~doc:
          "FILE memory record in the generic-json format of mina-bench-upload, \
           for the memory regression check"
    and branch =
      flag "--branch" (optional_with_default "unknown" string) ~doc:"NAME"
    and commit =
      flag "--commit" (optional_with_default "unknown" string) ~doc:"SHA"
    in
    { file; memory_file; branch; commit }
end

(* A load run with its report and bench line; any failure fails it. *)
let run_and_report ~config ~client ~network ~db ~memory
    ~(perf_output : Perf_output.t) =
  let open Deferred.Or_error.Let_syntax in
  let%bind result = run ~config ~client ~db ~memory in
  print_report result ;
  let%bind () =
    Deferred.ok
      ( match
          influx_point result ~network ~branch:perf_output.branch
            ~commit:perf_output.commit
        with
      | Some point ->
          Writer.save perf_output.file
            ~contents:(Influxdb_line_protocol.to_line point ^ "\n")
      | None ->
          Progress.printf "load: nothing measured, no bench line" ;
          Deferred.unit )
  in
  let%bind () =
    Deferred.ok
      ( match perf_output.memory_file with
      | None ->
          Deferred.unit
      | Some file -> (
          (* The regression check of mina-bench-upload compares a field
             with the same measurement and field of earlier runs, and does
             not look at tags: the measurement names the network, so that
             devnet and mainnet runs are not mixed. *)
          match
            Memory.record
              ~measurement:("rosetta_load_memory_" ^ Network.to_string network)
              ~tags:[ ("network", Network.to_string network) ]
              result.memory
          with
          | Some record ->
              Writer.save file ~contents:(Yojson.Safe.to_string record ^ "\n")
          | None ->
              Progress.printf "load: no memory sample, no memory record" ;
              Deferred.unit ) )
  in
  match result.failures with
  | [] ->
      return ()
  | failures ->
      Deferred.Or_error.error_string (String.concat ~sep:"\n" failures)
