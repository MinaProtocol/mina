(* Rosetta /search/transactions (Lib.Search.Sql.run) on hand-built archives:
   which transactions an account matches, which blocks are visible, and how
   pages split a result. Rows read "<transaction> @ <block>" (see Fixture).
   The "memory" suite checks that the database connection does not keep
   preparing statements. Needs the PostgreSQL server MINA_TEST_POSTGRES
   names. *)

open Core
open Fixture

(* The fee payer always matches a user command; its source and receiver only
   when the command was applied. *)
let which_transactions_an_account_matches () =
  let chain = Chain.create () in
  let alice = Chain.account chain "alice" in
  let bob = Chain.account chain "bob" in
  let carol = Chain.account chain "carol" in
  let dave = Chain.account chain "dave" in
  let erin = Chain.account chain "erin" in
  let b1 = Chain.canonical chain ~height:1 "b1" in
  let b2 = Chain.canonical chain ~parent:b1 ~height:2 "b2" in
  Chain.delegation chain "delegate_ab" ~from:alice ~to_:bob ~in_:[ b1 ] ;
  Chain.payment chain "pay_self" ~from:alice ~to_:alice ~in_:[ b1 ] ;
  Chain.payment chain "pay_ab" ~from:alice ~to_:bob ~in_:[ b2 ] ;
  Chain.payment chain "pay_ac_failed" ~from:alice ~to_:carol ~in_:[ b2 ]
    ~status:(Failed "Amount_insufficient_to_create_account") ;
  Chain.payment chain "pay_da_by_erin" ~fee_payer:erin ~from:dave ~to_:alice
    ~in_:[ b2 ] ;
  with_search chain (fun s ->
      let q = Search.query s and find = Search.rows s in
      (* the same answer whether the account is an address or an account
         identifier *)
      let expect_for name expected =
        expect (name ^ ", by address")
          ~found:(find (q ~address:name ()))
          expected ;
        expect
          (name ^ ", by account identifier")
          ~found:(find (q ~account:name ()))
          expected
      in
      let everything_of_alice =
        [ "delegate_ab @ b1"
        ; "pay_self @ b1"
        ; "pay_ab @ b2"
        ; "pay_ac_failed @ b2"
        ; "pay_da_by_erin @ b2"
        ]
      in
      expect_for "alice" everything_of_alice ;
      expect_for "bob" [ "delegate_ab @ b1"; "pay_ab @ b2" ] ;
      expect_for "carol" [] (* receiver of a failed payment only *) ;
      expect_for "dave" [ "pay_da_by_erin @ b2" ] (* source *) ;
      expect_for "erin" [ "pay_da_by_erin @ b2" ] (* fee payer *) ;

      expect "another token"
        ~found:
          (find
             (q ~account:"alice"
                ~token:"wfG3GivPMttpt6nQnPuX9eDPnoyA5RJZY23LTc4kkNkCRH2gUd" () ) )
        [] ;
      expect "payments to bob"
        ~found:(find (q ~address:"bob" ~op_type:"payment_receiver_inc" ()))
        [ "pay_ab @ b2" ] ;
      expect "delegations to bob"
        ~found:(find (q ~address:"bob" ~op_type:"delegate_change" ()))
        [ "delegate_ab @ b1" ] ;
      expect "alice's failed transactions"
        ~found:(find (q ~address:"alice" ~op_status:"failed" ()))
        [ "pay_ac_failed @ b2" ] ;
      expect "alice's successful transactions"
        ~found:(find (q ~address:"alice" ~success:true ()))
        (List.filter everything_of_alice
           ~f:(Fn.non (String.equal "pay_ac_failed @ b2")) ) ;
      expect "alice up to block 1"
        ~found:(find (q ~address:"alice" ~max_block:1 ()))
        [ "delegate_ab @ b1"; "pay_self @ b1" ] ;
      expect "alice AND a transaction of hers"
        ~found:(find (q ~address:"alice" ~transaction:"pay_da_by_erin" ()))
        [ "pay_da_by_erin @ b2" ] ;
      expect "bob AND a transaction not his"
        ~found:(find (q ~address:"bob" ~transaction:"pay_da_by_erin" ()))
        [] ;
      expect "carol OR a transaction"
        ~found:
          (find
             (q ~operator:`Or ~address:"carol" ~transaction:"pay_da_by_erin" ()) )
        [ "pay_da_by_erin @ b2" ] )

(* Visible: canonical blocks, and pending blocks above the canonical tip. *)
let which_blocks_are_visible () =
  let chain = Chain.create () in
  let alice = Chain.account chain "alice" in
  let bob = Chain.account chain "bob" in
  (* A - B - C - pending_4     canonical tip C at height 3
       \   \
        \   pending_3          pending at the tip's height
         B_orphan, pending_2   orphaned / pending below the tip *)
  let a = Chain.canonical chain ~height:1 "A" in
  let b = Chain.canonical chain ~parent:a ~height:2 "B" in
  let c = Chain.canonical chain ~parent:b ~height:3 "C" in
  let pending_4 = Chain.pending chain ~parent:c ~height:4 "pending_4" in
  let pending_3 = Chain.pending chain ~parent:b ~height:3 "pending_3" in
  let b_orphan = Chain.orphaned chain ~parent:a ~height:2 "B_orphan" in
  let pending_2 = Chain.pending chain ~parent:a ~height:2 "pending_2" in
  List.iter
    [ (a, "A")
    ; (b, "B")
    ; (c, "C")
    ; (pending_4, "pending_4")
    ; (pending_3, "pending_3")
    ; (b_orphan, "B_orphan")
    ; (pending_2, "pending_2")
    ]
    ~f:(fun (block, name) ->
      Chain.payment chain ("pay in " ^ name) ~from:alice ~to_:bob ~in_:[ block ] ;
      Chain.coinbase chain ~to_:alice block ) ;
  Chain.payment chain "pay in B and B_orphan" ~from:alice ~to_:bob
    ~in_:[ b_orphan; b ] ;
  Chain.zkapp chain "zkapp in C" ~fee_payer:alice ~updating:[ bob ] ~in_:[ c ] ;
  Chain.zkapp chain "zkapp in B_orphan" ~fee_payer:alice ~updating:[ bob ]
    ~in_:[ b_orphan ] ;
  with_search chain (fun s ->
      let q = Search.query s and find = Search.rows s in
      let everything_visible =
        [ "pay in A @ A"
        ; "pay in B @ B"
        ; "pay in C @ C"
        ; "pay in pending_4 @ pending_4"
        ; "pay in B and B_orphan @ B"
        ; "coinbase to alice @ A"
        ; "coinbase to alice @ B"
        ; "coinbase to alice @ C"
        ; "coinbase to alice @ pending_4"
        ; "zkapp in C @ C"
        ]
      in
      expect "alice, by address"
        ~found:(find (q ~address:"alice" ()))
        everything_visible ;
      expect "alice, by account identifier"
        ~found:(find (q ~account:"alice" ()))
        everything_visible ;
      (* by transaction hash: no account narrows the search *)
      let expect_transaction name expected =
        expect name ~found:(find (q ~transaction:name ())) expected
      in
      expect_transaction "pay in C" [ "pay in C @ C" ] ;
      expect_transaction "pay in pending_4" [ "pay in pending_4 @ pending_4" ] ;
      expect_transaction "pay in pending_3" [] ;
      expect_transaction "pay in pending_2" [] ;
      expect_transaction "pay in B_orphan" [] ;
      expect_transaction "pay in B and B_orphan" [ "pay in B and B_orphan @ B" ] ;
      expect_transaction "zkapp in B_orphan" [] )

(* A zkApp command with a fee payer and no account update is found like any
   other: by its hash, by the fee payer as an address or an account
   identifier, and by the type of its one operation, the fee payer's. *)
let a_zkapp_command_with_no_account_update () =
  let chain = Chain.create () in
  let alice = Chain.account chain "alice" in
  let bob = Chain.account chain "bob" in
  let b1 = Chain.canonical chain ~height:1 "b1" in
  Chain.zkapp chain "fee payer only" ~fee_payer:alice ~updating:[] ~in_:[ b1 ] ;
  Chain.zkapp chain "updating bob" ~fee_payer:alice ~updating:[ bob ]
    ~in_:[ b1 ] ;
  with_search chain (fun s ->
      let q = Search.query s and find = Search.rows s in
      let both = [ "fee payer only @ b1"; "updating bob @ b1" ] in
      expect "by transaction hash"
        ~found:(find (q ~transaction:"fee payer only" ()))
        [ "fee payer only @ b1" ] ;
      expect "alice, by address" ~found:(find (q ~address:"alice" ())) both ;
      expect "alice, by account identifier"
        ~found:(find (q ~account:"alice" ()))
        both ;
      expect "bob, by address"
        ~found:(find (q ~address:"bob" ()))
        [ "updating bob @ b1" ] ;
      let of_type op_type = find (q ~address:"alice" ~op_type ()) in
      expect "with a fee payer operation"
        ~found:(of_type "zkapp_fee_payer_dec")
        both ;
      expect "with a balance update"
        ~found:(of_type "zkapp_balance_update")
        [ "updating bob @ b1" ] ;
      expect "with an account creation fee"
        ~found:(of_type "account_creation_fee_via_zkapp")
        [] ;
      Alcotest.(check (list (pair string (list string))))
        "its operations"
        [ ("fee payer only @ b1", [ "zkapp_fee_payer_dec" ]) ]
        (Search.operation_types s (q ~transaction:"fee payer only" ())) )

(* Pages of any size, read by following next_offset, add up to the whole
   result in its order, and every page reports the size of the whole result
   as total_count. *)
let pages_add_up_to_the_whole ~with_coinbases_and_zkapps () =
  let chain = Chain.create () in
  let alice = Chain.account chain "alice" in
  let bob = Chain.account chain "bob" in
  let blocks = Chain.canonical_chain chain ~length:4 in
  List.iteri blocks ~f:(fun i block ->
      List.iter [ 1; 2; 3 ] ~f:(fun n ->
          Chain.payment chain
            (sprintf "pay %d in h%d" n (i + 1))
            ~from:alice ~to_:bob ~in_:[ block ] ) ;
      if with_coinbases_and_zkapps then Chain.coinbase chain ~to_:alice block ) ;
  if with_coinbases_and_zkapps then
    List.iteri (List.take blocks 2) ~f:(fun i block ->
        Chain.zkapp chain
          (sprintf "zkapp in h%d" (i + 1))
          ~fee_payer:alice ~updating:[ bob ] ~in_:[ block ] ) ;
  if with_coinbases_and_zkapps then
    Chain.zkapp chain "fee payer only in h3" ~fee_payer:alice ~updating:[]
      ~in_:[ List.nth_exn blocks 2 ] ;
  let whole_size = 12 + if with_coinbases_and_zkapps then 4 + 3 else 0 in
  with_search chain (fun s ->
      (* AND lets the account narrow the search; OR does not *)
      List.iter
        [ (`And, "AND"); (`Or, "OR") ]
        ~f:(fun (operator, label) ->
          let alice_s = Search.query s ~operator ~address:"alice" () in
          let whole = Search.run s alice_s in
          Alcotest.(check int)
            (label ^ ": the whole result")
            whole_size (List.length whole.rows) ;
          Alcotest.(check int)
            (label ^ ": its total_count")
            whole_size whole.total_count ;
          List.iter (List.range 1 8) ~f:(fun size ->
              let pages = Search.pages s ~size alice_s in
              let what = sprintf "%s, pages of %d" label size in
              List.iter pages ~f:(fun page ->
                  Alcotest.(check int)
                    (what ^ ": total_count") whole_size page.total_count ;
                  Alcotest.(check bool)
                    (what ^ ": not over-full") true
                    (List.length page.rows <= size) ) ;
              Alcotest.(check (list string))
                (what ^ ": add up to the whole")
                whole.rows
                (List.concat_map pages ~f:(fun page -> page.rows)) ) ;
          let past_the_end =
            Search.run s
              { alice_s with offset = Some (Int64.of_int whole_size) }
          in
          Alcotest.(check (list string))
            (label ^ ": past the end, nothing")
            [] past_the_end.rows ;
          Alcotest.(check int)
            (label ^ ": past the end, still the total_count")
            whole_size past_the_end.total_count ) )

(* A request with no limit gets pages of the default size, and a limit of the
   maximum gets pages of the maximum size. Both lead through the whole result
   by next_offset. A limit of 0 gets no transactions, and a limit over the
   maximum is an error that names the maximum. *)
let page_size_has_a_default_and_a_maximum () =
  let default_size =
    Int64.to_int_exn Lib.Search.Transaction_query.default_page_size
  in
  let max_size = Int64.to_int_exn Lib.Search.Transaction_query.max_page_size in
  let chain = Chain.create () in
  let alice = Chain.account chain "alice" in
  let bob = Chain.account chain "bob" in
  let blocks = Chain.canonical_chain chain ~length:4 in
  let whole_size = max_size + 5 in
  List.iter (List.range 0 whole_size) ~f:(fun i ->
      Chain.payment chain (sprintf "pay %d" i) ~from:alice ~to_:bob
        ~in_:[ List.nth_exn blocks (i * List.length blocks / whole_size) ] ) ;
  with_search chain (fun s ->
      let no_limit = Search.query s ~address:"alice" () in
      let at_the_maximum = Search.query s ~address:"alice" ~limit:max_size () in
      let whole =
        List.concat_map (Search.pages s ~size:250 no_limit) ~f:(fun page ->
            page.rows )
      in
      Alcotest.(check int) "the whole result" whole_size (List.length whole) ;
      List.iter
        [ ("no limit", no_limit, default_size)
        ; ("a limit of the maximum", at_the_maximum, max_size)
        ]
        ~f:(fun (what, request, size) ->
          let pages = Search.pages s request in
          let first = List.hd_exn pages in
          Alcotest.(check int)
            (what ^ ": size of the first page")
            size (List.length first.rows) ;
          Alcotest.(check (option int))
            (what ^ ": next_offset of the first page")
            (Some size) first.next_offset ;
          List.iter pages ~f:(fun page ->
              Alcotest.(check int)
                (what ^ ": total_count") whole_size page.total_count ;
              Alcotest.(check bool)
                (what ^ ": not over-full") true
                (List.length page.rows <= size) ) ;
          Alcotest.(check (list string))
            (what ^ ": pages add up to the whole")
            whole
            (List.concat_map pages ~f:(fun page -> page.rows)) ) ;
      let none = Search.run s (Search.query s ~address:"alice" ~limit:0 ()) in
      Alcotest.(check (list string))
        "a limit of 0: no transactions" [] none.rows ;
      Alcotest.(check int)
        "a limit of 0: the total_count" whole_size none.total_count ;
      Alcotest.(check (option int))
        "a limit of 0: next_offset is the same offset" (Some 0) none.next_offset ;
      Alcotest.check_raises "a limit over the maximum is an error"
        (Failure
           (Rosetta_lib.Errors.show
              (Rosetta_lib.Errors.create
                 (`Exception
                   (sprintf "limit %d is above the maximum of %d" (max_size + 1)
                      max_size ) ) ) ) )
        (fun () ->
          ignore
            ( Search.run s
                (Search.query s ~address:"alice" ~limit:(max_size + 1) ())
              : Search.result ) ) )

(* Rosetta builds every database request once, so the connection that serves
   it holds one prepared statement for each query shape, however many requests
   arrive and whatever values they carry. A request built per call, or a value
   rendered into the SQL text, adds a statement on every call. *)
let prepared_statements_stay_bounded () =
  let chain = Chain.create () in
  let alice = Chain.account chain "alice" in
  let bob = Chain.account chain "bob" in
  let carol = Chain.account chain "carol" in
  let blocks = Chain.canonical_chain chain ~length:4 in
  List.iteri blocks ~f:(fun i block ->
      Chain.payment chain
        (sprintf "pay in h%d" (i + 1))
        ~from:alice ~to_:bob ~in_:[ block ] ;
      Chain.coinbase chain ~to_:carol block ) ;
  Chain.delegation chain "delegate_ab" ~from:alice ~to_:bob
    ~in_:[ List.hd_exn blocks ] ;
  Chain.zkapp chain "zkapp in h2" ~fee_payer:alice ~updating:[ bob ]
    ~in_:[ List.nth_exn blocks 1 ] ;
  let transactions =
    [ "pay in h1"; "pay in h2"; "pay in h3"; "pay in h4"; "delegate_ab" ]
  in
  with_search chain (fun s ->
      let q = Search.query s in
      (* Every query shape, with values that change from round to round. Each
         choice of a filter is between two values (a choice can change the SQL,
         as success:true and success:false do), so rounds 0 and 1 together
         use every shape. *)
      let search request = ignore (Search.run s request : Search.result) in
      (* the values of round [i] cycle through their choices *)
      let choose i l = List.nth_exn l (i % List.length l) in
      (* the block queries of round [i]: the latest block, then one block by
         height, by hash and by both *)
      let block_queries i =
        let height = Int64.of_int (1 + (i % 4)) in
        let hash = Chain.key_of s.chain (sprintf "h%Ld" height) in
        Search.block s None ;
        Search.block s (Some (`This (`Height height))) ;
        Search.block s (Some (`That (`Hash hash))) ;
        Search.block s (Some (`Those (`Height height, `Hash hash)))
      in
      (* the filter queries of round [i] under one [operator] *)
      let filter_queries i operator =
        let address = choose i [ "alice"; "bob" ] in
        let transaction = choose i transactions in
        let offset = i % 3 and limit = 1 + (i % 4) in
        search (q ~operator ~address ()) ;
        search (q ~operator ~address ~offset ~limit ()) ;
        search (q ~operator ~account:(choose i [ "bob"; "carol" ]) ~limit ()) ;
        search (q ~operator ~transaction ()) ;
        search (q ~operator ~address:"alice" ~transaction ()) ;
        search
          (q ~operator ~address:"alice"
             ~op_type:(choose i [ "payment_receiver_inc"; "delegate_change" ])
             () ) ;
        search
          (q ~operator ~address:"alice"
             ~op_status:(choose i [ "applied"; "failed" ])
             () ) ;
        search (q ~operator ~address:"bob" ~success:(i % 2 = 0) ()) ;
        search (q ~operator ~address:"alice" ~max_block:(1 + (i % 4)) ())
      in
      let round i =
        List.iter [ `And; `Or ] ~f:(filter_queries i) ;
        block_queries i
      in
      round 0 ;
      round 1 ;
      let after_warm_up = Search.prepared_statements s in
      Alcotest.(check bool)
        "the connection's prepared statements are visible" true
        (after_warm_up > 0) ;
      List.iter (List.range 2 20) ~f:round ;
      Alcotest.(check int)
        "no prepared statement added after every shape was used" after_warm_up
        (Search.prepared_statements s) )

let () =
  Alcotest.run "rosetta search"
    [ ( "search_transactions"
      , [ Alcotest.test_case "which transactions an account matches" `Quick
            which_transactions_an_account_matches
        ; Alcotest.test_case "which blocks are visible" `Quick
            which_blocks_are_visible
        ; Alcotest.test_case "a zkApp command with no account update" `Quick
            a_zkapp_command_with_no_account_update
        ; Alcotest.test_case "pages of user commands add up to the whole" `Quick
            (pages_add_up_to_the_whole ~with_coinbases_and_zkapps:false)
        ; Alcotest.test_case
            "pages across user, internal and zkApp commands add up to the whole"
            `Quick
            (pages_add_up_to_the_whole ~with_coinbases_and_zkapps:true)
        ; Alcotest.test_case "the page size has a default and a maximum" `Quick
            page_size_has_a_default_and_a_maximum
        ] )
      (* the memory gate, kept apart from the other suites *)
    ; ( "memory"
      , [ Alcotest.test_case
            "prepared statements stay bounded across searches and blocks" `Quick
            prepared_statements_stay_bounded
        ] )
    ]
