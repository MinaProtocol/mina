open Core_kernel
open Parallel_scan

let job_done = function Available_job.Base x -> x | Merge (x, y) -> x + y

(** Updates a scan state many times, adding varying amounts of data and
    completing either just the jobs that the data requires or a few more, so
    that rounds of work are often left part done. Calls [f] with each state. *)
let iter_states ~delay ~f =
  let max_base_jobs = 16 in
  let random = ref 1 in
  let next_random bound =
    random := ((!random * 1103515245) + 12345) land 0x7fffffff ;
    (!random lsr 16) % bound
  in
  let state = ref (empty ~max_base_jobs ~delay) in
  for _ = 1 to 500 do
    let data = List.init (next_random (max_base_jobs + 1)) ~f:succ in
    let required =
      List.concat (jobs_for_slots !state ~slots:(List.length data))
    in
    let { Space_partition.first = space, jobs_on_current_tree; _ } =
      partition_if_overflowing !state
    in
    let jobs =
      if List.length data <= space && next_random 2 = 0 then
        List.take
          (List.concat (jobs_for_next_update !state))
          (min jobs_on_current_tree (List.length required + 2))
      else required
    in
    let completed_jobs = List.map jobs ~f:job_done in
    let _, state' = update !state ~data ~completed_jobs |> Or_error.ok_exn in
    f state' ;
    state := state'
  done

(* Each block's staged ledger hash covers its scan state's hash, so changing
   these is a hard fork. *)
let%test_unit "scan state hashes are stable" =
  List.iter
    [ (0, "c5c382cdc1fb866959a0eafda2cbf6b3cc6ba9a1b874d63c79e7afe464436185")
    ; (1, "b167d497d74263243ed5bba7cf216f13bd64ecd61f0aad993fe008d360ba5d66")
    ; (2, "371a5dbffa581a837abbe0e325172836ec181cbcf391340047275dbcaeca20ae")
    ]
    ~f:(fun (delay, expected) ->
      let hashes = ref (Digestif.SHA256.init ()) in
      iter_states ~delay ~f:(fun state ->
          let hash = State.hash state Int.to_string Int.to_string in
          hashes :=
            Digestif.SHA256.feed_string !hashes
              (Digestif.SHA256.to_raw_string hash) ) ;
      [%test_eq: string] Digestif.SHA256.(to_hex (get !hashes)) expected )
