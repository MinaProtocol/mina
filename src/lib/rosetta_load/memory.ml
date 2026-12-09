(* Resident memory of the services under load, sampled during the run. The
   load tool does not check it against a limit. A memory record goes to the
   bench database, and a separate CI job compares it with earlier runs. *)

open Core
open Async

type t =
  { groups : (string * (unit -> float option Deferred.t)) list
  ; samples : (string, float list) Hashtbl.t
  }

(* [groups] maps a report name ("rosetta") to how to measure it in MiB; [None]
   is a sample that could not be taken. *)
let create groups = { groups; samples = Hashtbl.create (module String) }

let none = create []

(* The [VmRSS] line of a [/proc/<pid>/status] file, in MiB. A kernel thread
   has no such line. *)
let vm_rss_mib status =
  List.find_map (String.split_lines status) ~f:(fun line ->
      match String.lsplit2 line ~on:':' with
      | Some ("VmRSS", value) -> (
          match String.split (String.strip value) ~on:' ' with
          | [ kib; "kB" ] ->
              Option.try_with (fun () ->
                  Float.of_int (Int.of_string kib) /. 1024. )
          | _ ->
              None )
      | _ ->
          None )

(* The RSS of process [pid] in MiB; [None] when it has gone. *)
let rss_of_pid pid =
  match%map
    Monitor.try_with (fun () ->
        Reader.file_contents (sprintf "/proc/%d/status" pid) )
  with
  | Ok status ->
      vm_rss_mib status
  | Error _ ->
      None

(* The RSS of every process whose name ([/proc/<pid>/comm], at most 15
   characters) is [name], summed; [None] when there is no such process. The
   same measure as [ps -o rss] summed over [pgrep -x name]. *)
let rss_of_name name =
  let%bind entries =
    Monitor.try_with (fun () -> Sys.readdir "/proc")
    >>| Result.ok
    >>| Option.value ~default:[||]
  in
  let pids =
    Array.filter_map entries ~f:(fun e ->
        Option.try_with (fun () -> Int.of_string e) )
    |> Array.to_list
  in
  let%map rss =
    Deferred.List.filter_map pids ~f:(fun pid ->
        match%bind
          Monitor.try_with (fun () ->
              Reader.file_contents (sprintf "/proc/%d/comm" pid) )
        with
        | Ok comm when String.equal (String.strip comm) name ->
            rss_of_pid pid
        | _ ->
            return None )
  in
  if List.is_empty rss then None
  else Some (List.sum (module Float) rss ~f:Fn.id)

(* Groups from [--memory] items "report=process", for example
   "rosetta=mina-rosetta": each group is the summed RSS of the processes of
   that name. *)
let groups_of_names items =
  List.map items ~f:(fun (report, process) ->
      (report, fun () -> rss_of_name process) )

let parse_item s =
  match String.lsplit2 s ~on:'=' with
  | Some (report, process)
    when (not (String.is_empty report)) && not (String.is_empty process) ->
      (report, process)
  | _ ->
      failwithf "--memory: %S is not REPORT=PROCESS" s ()

(* The [--memory] flag: [[]] when it is not given. *)
let param =
  let%map_open.Command items =
    flag "--memory"
      (optional_with_default [] (Arg_type.comma_separated string))
      ~doc:
        "REPORT=PROCESS,... sample the RSS of the processes of each name \
         during the load run, for example \
         postgres=postgres,rosetta=mina-rosetta,archive=mina-archive"
  in
  List.map items ~f:parse_item

let sample t =
  Deferred.List.iter t.groups ~f:(fun (name, measure) ->
      match%map measure () with
      | Some mib when Float.( > ) mib 0. ->
          Hashtbl.add_multi t.samples ~key:name ~data:mib
      | _ ->
          () )

(* [nan] for a group with no sample. *)
type stats = { max : float; p95 : float; p99 : float; median : float }

let stats t =
  let module S = Bench_stats in
  List.map t.groups ~f:(fun (name, _) ->
      let sorted = S.sorted (Hashtbl.find_multi t.samples name) in
      let or_nan = Option.value ~default:Float.nan in
      ( name
      , { max = or_nan (S.max sorted)
        ; p95 = or_nan (S.percentile sorted 0.95)
        ; p99 = or_nan (S.percentile sorted 0.99)
        ; median = or_nan (S.percentile sorted 0.5)
        } ) )

(* The memory record in the [generic-json] format of [mina-bench-upload]:
   a list of one point. A field with no sample is left out. [None] when no
   field is left. [mina-bench-upload] adds the branch tag. *)
let record ~measurement ~tags (stats : (string * stats) list) =
  let fields =
    List.concat_map stats ~f:(fun (name, m) ->
        [ (name ^ "_max_mib", m.max)
        ; (name ^ "_p95_mib", m.p95)
        ; (name ^ "_median_mib", m.median)
        ] )
    |> List.filter_map ~f:(fun (key, value) ->
           Option.some_if (Float.is_finite value) (key, `Float value) )
  in
  Option.some_if
    (not (List.is_empty fields))
    (`List
      [ `Assoc
          [ ("measurement", `String measurement)
          ; ("tags", `Assoc (List.map tags ~f:(fun (k, v) -> (k, `String v))))
          ; ("fields", `Assoc fields)
          ]
      ] )
