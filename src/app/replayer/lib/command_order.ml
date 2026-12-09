open Core_kernel

type key = int64 * int

type ('ic, 'uc, 'zc) next =
  | Done
  | Internal of 'ic * 'ic list
  | User of 'uc * 'uc list
  | Zkapp of 'zc * 'zc list

let compare_key = [%compare: int64 * int]

let next ~internal_key ~user_key ~zkapp_key ics ucs zcs =
  (* Candidates are in the order of preference for equal keys. A later
     candidate replaces the best one only if its key is strictly smaller. *)
  let candidates =
    List.filter_opt
      [ Option.map (List.hd ics) ~f:(fun ic ->
            (internal_key ic, Internal (ic, List.tl_exn ics)) )
      ; Option.map (List.hd ucs) ~f:(fun uc ->
            (user_key uc, User (uc, List.tl_exn ucs)) )
      ; Option.map (List.hd zcs) ~f:(fun zc ->
            (zkapp_key zc, Zkapp (zc, List.tl_exn zcs)) )
      ]
  in
  match candidates with
  | [] ->
      Done
  | first :: rest ->
      let _key, choice =
        List.fold rest ~init:first
          ~f:(fun ((best_key, _) as best) ((k, _) as c) ->
            if compare_key k best_key < 0 then c else best )
      in
      choice

let compare_internal ~key ~typ ic1 ic2 =
  let cmp = [%compare: int64 * int * int] (key ic1) (key ic2) in
  if cmp = 0 then
    match (typ ic1, typ ic2) with
    | "coinbase", "fee_transfer_via_coinbase" ->
        -1
    | "fee_transfer_via_coinbase", "coinbase" ->
        1
    | _ ->
        failwith
          "Two internal commands have the same global slot since genesis %Ld, \
           sequence no %d, and secondary sequence no %d, but are not a \
           coinbase and fee transfer via coinbase"
  else cmp
