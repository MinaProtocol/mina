open Core_kernel
module Command_order = Replayer_lib.Command_order
module First_pass_ledger_hashes = Replayer_lib.First_pass_ledger_hashes

(* a command is a (name, slot, sequence number) triple *)
type cmd = string * int64 * int [@@deriving sexp, compare]

let key ((_, slot, seq) : cmd) = (slot, seq)

let next ics ucs zcs =
  Command_order.next ~internal_key:key ~user_key:key ~zkapp_key:key ics ucs zcs

let name_of_next = function
  | Command_order.Done ->
      "done"
  | Internal ((n, _, _), _) | User ((n, _, _), _) | Zkapp ((n, _, _), _) ->
      n

let cmd n slot seq : cmd = (n, Int64.of_int slot, seq)

(* Reference model of [Command_order.next]: put the heads of the non-empty
   lists in the order internal, user, zkApp, sort them by key with a stable
   sort, and take the first one. *)
let reference ics ucs zcs =
  let heads =
    List.filter_opt
      [ Option.map (List.hd ics) ~f:(fun c -> (key c, `I))
      ; Option.map (List.hd ucs) ~f:(fun c -> (key c, `U))
      ; Option.map (List.hd zcs) ~f:(fun c -> (key c, `Z))
      ]
  in
  let sorted =
    List.stable_sort heads ~compare:(fun (k1, _) (k2, _) ->
        [%compare: int64 * int] k1 k2 )
  in
  Option.map (List.hd sorted) ~f:snd

let test_all_empty () =
  Alcotest.(check string) "done" "done" (name_of_next (next [] [] []))

let test_single_list () =
  let ics = [ cmd "i1" 1 0; cmd "i2" 1 1 ] in
  match next ics [] [] with
  | Internal ((n, _, _), rest) ->
      Alcotest.(check string) "head" "i1" n ;
      Alcotest.(check int) "rest length" 1 (List.length rest)
  | _ ->
      Alcotest.fail "expected internal command"

let test_smaller_slot_wins () =
  Alcotest.(check string)
    "user first" "u"
    (name_of_next (next [ cmd "i" 5 0 ] [ cmd "u" 4 9 ] [ cmd "z" 6 0 ]))

let test_sequence_number_breaks_slot_tie () =
  Alcotest.(check string)
    "zkapp first" "z"
    (name_of_next (next [ cmd "i" 5 2 ] [ cmd "u" 5 1 ] [ cmd "z" 5 0 ]))

let test_equal_keys_prefer_internal_user_zkapp () =
  let i = cmd "i" 5 1 and u = cmd "u" 5 1 and z = cmd "z" 5 1 in
  Alcotest.(check string) "i,u,z" "i" (name_of_next (next [ i ] [ u ] [ z ])) ;
  Alcotest.(check string) "u,z" "u" (name_of_next (next [] [ u ] [ z ])) ;
  Alcotest.(check string) "i,z" "i" (name_of_next (next [ i ] [] [ z ])) ;
  Alcotest.(check string) "z" "z" (name_of_next (next [] [] [ z ]))

(* The three lists have different element types and different key encodings,
   so each list must use its own key function:
   - internal command: (slot, seq)
   - user command: (seq, slot)
   - zkApp command: slot * 100 + seq *)
let test_each_list_uses_its_own_key () =
  let next ics ucs zcs =
    Command_order.next
      ~internal_key:(fun (slot, seq) -> (Int64.of_int slot, seq))
      ~user_key:(fun (seq, slot) -> (Int64.of_int slot, seq))
      ~zkapp_key:(fun v -> (Int64.of_int (v / 100), v mod 100))
      ics ucs zcs
  in
  let which = function
    | Command_order.Done ->
        "done"
    | Internal _ ->
        "internal"
    | User _ ->
        "user"
    | Zkapp _ ->
        "zkapp"
  in
  Alcotest.(check string)
    "internal has the smallest slot" "internal"
    (which (next [ (3, 0) ] [ (0, 5) ] [ 700 ])) ;
  Alcotest.(check string)
    "user has the smallest slot" "user"
    (which (next [ (9, 0) ] [ (0, 5) ] [ 700 ])) ;
  Alcotest.(check string)
    "zkapp has the smallest slot" "zkapp"
    (which (next [ (9, 0) ] [ (0, 8) ] [ 300 ])) ;
  Alcotest.(check string)
    "zkapp sequence number is used" "zkapp"
    (which (next [ (5, 2) ] [ (3, 5) ] [ 501 ])) ;
  Alcotest.(check string)
    "user sequence number is used" "user"
    (which (next [ (5, 2) ] [ (1, 5) ] [ 502 ]))

let test_rest_is_tail_of_chosen_list () =
  match next [ cmd "i" 9 0 ] [ cmd "u1" 1 0; cmd "u2" 2 0 ] [ cmd "z" 3 0 ] with
  | User ((n, _, _), rest) ->
      Alcotest.(check string) "head" "u1" n ;
      Alcotest.(check (list string))
        "rest" [ "u2" ]
        (List.map rest ~f:(fun (n, _, _) -> n))
  | _ ->
      Alcotest.fail "expected user command"

(* Drain the three lists with [next]. At each step, the chosen list and head
   must match the reference model, and the returned rest must be the tail of
   the chosen list. The drained order must also be the stable sort by key of
   the concatenation internal @ user @ zkApp, which is a second model that does
   not look at the heads. *)
let test_matches_reference_on_random_lists () =
  let gen_list prefix =
    let open Quickcheck.Generator in
    let open Let_syntax in
    let%map keys = list (tuple2 (Int.gen_incl 0 4) (Int.gen_incl 0 3)) in
    List.take keys 6
    |> List.sort ~compare:[%compare: int * int]
    |> List.mapi ~f:(fun n (slot, seq) ->
           (sprintf "%s%d" prefix n, Int64.of_int slot, seq) )
  in
  let gen =
    Quickcheck.Generator.tuple3 (gen_list "i") (gen_list "u") (gen_list "z")
  in
  Quickcheck.test ~trials:2000 gen ~f:(fun (ics, ucs, zcs) ->
      let rec drain ~acc ics ucs zcs =
        let expected = reference ics ucs zcs in
        match (next ics ucs zcs, expected) with
        | Done, None ->
            List.rev acc
        | Internal (c, rest), Some `I ->
            [%test_eq: cmd] c (List.hd_exn ics) ;
            [%test_eq: cmd list] rest (List.tl_exn ics) ;
            drain ~acc:(c :: acc) rest ucs zcs
        | User (c, rest), Some `U ->
            [%test_eq: cmd] c (List.hd_exn ucs) ;
            [%test_eq: cmd list] rest (List.tl_exn ucs) ;
            drain ~acc:(c :: acc) ics rest zcs
        | Zkapp (c, rest), Some `Z ->
            [%test_eq: cmd] c (List.hd_exn zcs) ;
            [%test_eq: cmd list] rest (List.tl_exn zcs) ;
            drain ~acc:(c :: acc) ics ucs rest
        | _ ->
            Alcotest.fail "next differs from reference"
      in
      let drained = drain ~acc:[] ics ucs zcs in
      let expected_order =
        List.stable_sort
          (ics @ ucs @ zcs)
          ~compare:(fun c1 c2 -> [%compare: int64 * int] (key c1) (key c2))
      in
      [%test_eq: cmd list] drained expected_order )

type ic = { typ : string; slot : int64; seq : int; secondary : int }

let compare_ic =
  Command_order.compare_internal
    ~key:(fun ic -> (ic.slot, ic.seq, ic.secondary))
    ~typ:(fun ic -> ic.typ)

let ic typ slot seq secondary =
  { typ; slot = Int64.of_int slot; seq; secondary }

let test_internal_sorted_by_key () =
  let l =
    [ ic "fee_transfer" 2 0 0
    ; ic "fee_transfer" 1 5 0
    ; ic "coinbase" 1 5 1
    ; ic "fee_transfer" 1 4 7
    ]
  in
  let sorted = List.sort l ~compare:compare_ic in
  Alcotest.(check (list string))
    "order"
    [ "1,4,7"; "1,5,0"; "1,5,1"; "2,0,0" ]
    (List.map sorted ~f:(fun c -> sprintf "%Ld,%d,%d" c.slot c.seq c.secondary))

let test_internal_coinbase_before_fee_transfer_via_coinbase () =
  let cb = ic "coinbase" 1 1 1
  and ftvc = ic "fee_transfer_via_coinbase" 1 1 1 in
  Alcotest.(check int) "cb < ftvc" (-1) (compare_ic cb ftvc) ;
  Alcotest.(check int) "ftvc > cb" 1 (compare_ic ftvc cb)

let test_internal_equal_keys_other_types_fail () =
  let a = ic "fee_transfer" 1 1 1 and b = ic "fee_transfer" 1 1 1 in
  Alcotest.check_raises "raises"
    (Failure
       "Two internal commands have the same global slot since genesis %Ld, \
        sequence no %d, and secondary sequence no %d, but are not a coinbase \
        and fee transfer via coinbase" ) (fun () ->
      ignore (compare_ic a b : int) )

let test_internal_equal_keys_two_coinbases_fail () =
  let a = ic "coinbase" 1 1 1 and b = ic "coinbase" 1 1 1 in
  Alcotest.check_raises "raises"
    (Failure
       "Two internal commands have the same global slot since genesis %Ld, \
        sequence no %d, and secondary sequence no %d, but are not a coinbase \
        and fee transfer via coinbase" ) (fun () ->
      ignore (compare_ic a b : int) )

let hash n = Mina_base.Ledger_hash.of_hash (Snark_params.Tick.Field.of_int n)

let test_first_pass_empty () =
  let t = First_pass_ledger_hashes.create () in
  Alcotest.(check bool)
    "initial last snarked hash is the empty hash" true
    (Mina_base.Ledger_hash.equal
       (First_pass_ledger_hashes.get_last_snarked_hash t)
       Mina_base.Ledger_hash.empty_hash ) ;
  Alcotest.(check bool)
    "find on empty" true
    (Option.is_none (First_pass_ledger_hashes.find t (hash 1))) ;
  Alcotest.(check int)
    "no hashes" 0
    (List.length (First_pass_ledger_hashes.to_sorted_list t))

let test_first_pass_order_of_occurrence () =
  let t = First_pass_ledger_hashes.create () in
  List.iter [ 30; 10; 20 ] ~f:(fun n ->
      First_pass_ledger_hashes.add t (hash n) ) ;
  ( match First_pass_ledger_hashes.find t (hash 20) with
  | Some (_, n) ->
      Alcotest.(check int) "order of 20" 2 n
  | None ->
      Alcotest.fail "hash not found" ) ;
  Alcotest.(check bool)
    "sorted list is in order of occurrence" true
    (List.equal Mina_base.Ledger_hash.equal
       (First_pass_ledger_hashes.to_sorted_list t)
       [ hash 30; hash 10; hash 20 ] )

let test_first_pass_flush () =
  let t = First_pass_ledger_hashes.create () in
  List.iter [ 1; 2; 3; 4 ] ~f:(fun n -> First_pass_ledger_hashes.add t (hash n)) ;
  First_pass_ledger_hashes.flush_older_than t 2 ;
  Alcotest.(check bool)
    "kept those with order >= 2" true
    (List.equal Mina_base.Ledger_hash.equal
       (First_pass_ledger_hashes.to_sorted_list t)
       [ hash 3; hash 4 ] ) ;
  Alcotest.(check bool)
    "removed hash not found" true
    (Option.is_none (First_pass_ledger_hashes.find t (hash 1)))

let test_first_pass_instances_independent () =
  let a = First_pass_ledger_hashes.create ()
  and b = First_pass_ledger_hashes.create () in
  First_pass_ledger_hashes.add a (hash 1) ;
  First_pass_ledger_hashes.set_last_snarked_hash a (hash 1) ;
  Alcotest.(check bool)
    "other instance has no hash" true
    (Option.is_none (First_pass_ledger_hashes.find b (hash 1))) ;
  Alcotest.(check bool)
    "other instance has the empty hash as last snarked hash" true
    (Mina_base.Ledger_hash.equal
       (First_pass_ledger_hashes.get_last_snarked_hash b)
       Mina_base.Ledger_hash.empty_hash )

let () =
  let open Alcotest in
  run "replayer"
    [ ( "command order"
      , [ test_case "all empty" `Quick test_all_empty
        ; test_case "single list" `Quick test_single_list
        ; test_case "smaller slot wins" `Quick test_smaller_slot_wins
        ; test_case "sequence number breaks slot tie" `Quick
            test_sequence_number_breaks_slot_tie
        ; test_case "equal keys: internal, user, zkApp" `Quick
            test_equal_keys_prefer_internal_user_zkapp
        ; test_case "each list uses its own key" `Quick
            test_each_list_uses_its_own_key
        ; test_case "rest is tail of chosen list" `Quick
            test_rest_is_tail_of_chosen_list
        ; test_case "matches reference on random lists" `Quick
            test_matches_reference_on_random_lists
        ] )
    ; ( "internal command order"
      , [ test_case "sorted by key" `Quick test_internal_sorted_by_key
        ; test_case "coinbase before fee transfer via coinbase" `Quick
            test_internal_coinbase_before_fee_transfer_via_coinbase
        ; test_case "equal keys, other types fail" `Quick
            test_internal_equal_keys_other_types_fail
        ; test_case "equal keys, two coinbases fail" `Quick
            test_internal_equal_keys_two_coinbases_fail
        ] )
    ; ( "first pass ledger hashes"
      , [ test_case "empty" `Quick test_first_pass_empty
        ; test_case "order of occurrence" `Quick
            test_first_pass_order_of_occurrence
        ; test_case "flush older than" `Quick test_first_pass_flush
        ; test_case "instances are independent" `Quick
            test_first_pass_instances_independent
        ] )
    ]
