(* Statistics shared by the benchmark tools, so that their percentiles
   agree. *)

open Core_kernel

(** [sorted xs] is [xs] in ascending order, as an array. *)
let sorted xs =
  let a = Array.of_list xs in
  Array.sort a ~compare:Float.compare ;
  a

(** Nearest-rank percentile of the ascending array [sorted], [p] in [0, 1].
    [None] when there is no sample. *)
let percentile sorted p =
  let n = Array.length sorted in
  if n = 0 then None
  else
    let rank = Float.iround_up_exn (p *. Float.of_int n) in
    Some sorted.(Int.clamp_exn (rank - 1) ~min:0 ~max:(n - 1))

(** The middle value of the ascending array [sorted], or the mean of the two
    middle values for an even count. [None] when there is no sample. *)
let median sorted =
  let n = Array.length sorted in
  if n = 0 then None
  else if n % 2 = 1 then Some sorted.(n / 2)
  else Some ((sorted.((n / 2) - 1) +. sorted.(n / 2)) /. 2.)

(** The largest value of the ascending array [sorted]. *)
let max sorted =
  if Array.is_empty sorted then None else Some (Array.last sorted)
