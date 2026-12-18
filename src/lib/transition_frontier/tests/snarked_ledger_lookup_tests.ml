open Async_kernel
open Core_kernel
open Mina_base
open Frontier_base
open Deferred.Let_syntax
open Full_frontier.For_tests
module Ledger = Mina_ledger.Ledger

let%test_module "Snarked ledger lookup" =
  ( module struct
    let () =
      Backtrace.elide := false ;
      Async.Scheduler.set_record_backtraces true

    let verifier = verifier ()

    (* Long enough that a block's snarked ledger was ended by an ancestor
       still above the root, as on a real network where proofs land well
       within k blocks. With the default length it is always below the root. *)
    let max_length = 40

    let create_frontier () =
      create_frontier ~max_length ~epoch_ledger_backing_type:Stable_db ()

    (* How many lookups the ledgers below the root could not answer. *)
    let above_root = ref 0

    let add_breadcrumb frontier breadcrumb =
      let diffs = Full_frontier.calculate_diffs frontier breadcrumb in
      ignore
        ( Full_frontier.apply_diffs frontier diffs ~has_long_catchup_job:false
            ~enable_epoch_ledger_sync:`Disabled
          : [ `New_root_and_diffs_with_mutants of
              Root_identifier.t option * Diff.Full.With_mutant.t list ] )

    let snarked_ledger_hash breadcrumb =
      Breadcrumb.protocol_state breadcrumb
      |> Mina_state.Protocol_state.blockchain_state
      |> Mina_state.Blockchain_state.snarked_ledger_hash
      |> Frozen_ledger_hash.to_ledger_hash

    (* Every block's snarked ledger can be read from the frontier: it is the
       root snarked ledger, or [find_snarked_ledger] returns a ledger with that
       hash. Returns how many blocks needed [find_snarked_ledger]. *)
    let check_every_block frontier =
      let root_hash = Full_frontier.For_tests.root_ledger_hash frontier in
      List.count (Full_frontier.all_breadcrumbs frontier) ~f:(fun breadcrumb ->
          let expected = snarked_ledger_hash breadcrumb in
          if Ledger_hash.equal expected root_hash then false
          else
            match Full_frontier.find_snarked_ledger frontier expected with
            | Some ledger ->
                [%test_eq: Ledger_hash.t] expected (Ledger.merkle_root ledger) ;
                if
                  Option.is_none
                    (Full_frontier.find_ledger_below_root frontier expected)
                then incr above_root ;
                true
            | None ->
                failwithf
                  !"The frontier holds no snarked ledger %{sexp: \
                    Ledger_hash.t} for block %{sexp: State_hash.t}"
                  expected
                  (Breadcrumb.state_hash breadcrumb)
                  () )

    let%test_unit "Every block's snarked ledger is found while the root moves" =
      Quickcheck.test
        (gen_breadcrumb_seq ~include_snark_work:true ~verifier (max_length * 2))
        ~trials:2
        ~f:(fun make_seq ->
          Async.Thread_safe.block_on_async_exn (fun () ->
              let%bind frontier = create_frontier () in
              let%map seq = make_seq (Full_frontier.root frontier) in
              above_root := 0 ;
              let found =
                List.sum
                  (module Int)
                  seq
                  ~f:(fun breadcrumb ->
                    add_breadcrumb frontier breadcrumb ;
                    check_every_block frontier )
              in
              if found = 0 then
                failwith
                  "No block's snarked ledger was ahead of the root, so the \
                   test checked nothing" ;
              if !above_root = 0 then
                failwith
                  "Every snarked ledger was below the root, so the lookup \
                   above the root was never checked" ;
              clean_up_persistent_root ~frontier ) )

    let%test_unit "Snarked ledgers on two branches are both found" =
      (* A shared prefix long enough to emit proofs, then two branches off its
         tip, so blocks on both branches hold snarked ledgers above the root. *)
      let gen_chains =
        let open Quickcheck.Generator.Let_syntax in
        let gen_seq n =
          gen_breadcrumb_seq ~include_snark_work:true ~verifier n
        in
        let%bind prefix = gen_seq (max_length / 2) in
        let%bind short_branch = gen_seq 2 in
        let%map long_branch = gen_seq 3 in
        (prefix, short_branch, long_branch)
      in
      Quickcheck.test gen_chains ~trials:2
        ~f:(fun (make_prefix, make_short_branch, make_long_branch) ->
          Async.Thread_safe.block_on_async_exn (fun () ->
              let%bind frontier = create_frontier () in
              let%bind prefix = make_prefix (Full_frontier.root frontier) in
              List.iter prefix ~f:(add_breadcrumb frontier) ;
              let fork = List.last_exn prefix in
              let%bind short_branch = make_short_branch fork in
              let%map long_branch = make_long_branch fork in
              List.iter
                (short_branch @ long_branch)
                ~f:(add_breadcrumb frontier) ;
              [%test_eq: State_hash.t]
                (Breadcrumb.state_hash (List.last_exn long_branch))
                (Breadcrumb.state_hash (Full_frontier.best_tip frontier)) ;
              let on_branches =
                List.count (short_branch @ long_branch) ~f:(fun breadcrumb ->
                    let expected = snarked_ledger_hash breadcrumb in
                    (not
                       (Ledger_hash.equal expected
                          (Full_frontier.For_tests.root_ledger_hash frontier) ) )
                    &&
                    match
                      Full_frontier.find_snarked_ledger frontier expected
                    with
                    | Some ledger ->
                        [%test_eq: Ledger_hash.t] expected
                          (Ledger.merkle_root ledger) ;
                        true
                    | None ->
                        failwith "A branch block's snarked ledger is not found" )
              in
              ignore (check_every_block frontier : int) ;
              if on_branches = 0 then
                failwith
                  "No branch block's snarked ledger was ahead of the root, so \
                   the test checked nothing" ;
              clean_up_persistent_root ~frontier ) )

    let%test_unit "An unknown hash finds nothing" =
      Async.Thread_safe.block_on_async_exn (fun () ->
          let%map frontier = create_frontier () in
          let unknown = Ledger_hash.empty_hash in
          [%test_eq: bool] false
            (Option.is_some
               (Full_frontier.find_snarked_ledger frontier unknown) ) ;
          clean_up_persistent_root ~frontier )
  end )
