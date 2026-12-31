open Core_kernel
open Async
open Currency
open Pipe_lib

module Make_test (Make_selection_method : Intf.Make_selection_method_intf) =
struct
  module T = Inputs.Test_inputs
  module Lib = Work_lib.Make (T)
  module Selection_method = Make_selection_method (Lib)

  let gen_staged_ledger =
    (*Staged_ledger for tests is a list of work specs*)
    Quickcheck.Generator.list
    @@ Snark_work_lib.Work.Single.Spec.gen Int.quickcheck_generator Fee.gen

  let precomputed_values = Precomputed_values.for_unit_tests

  let init_state sl logger =
    let tf_reader, tf_writer = Broadcast_pipe.create None in
    let work_state =
      Lib.State.init ~frontier_broadcast_pipe:tf_reader ~logger
    in
    let%map () = Broadcast_pipe.Writer.write tf_writer (Some sl) in
    work_state

  let%test_unit "Workspec chunk doesn't send same things again" =
    Backtrace.elide := false ;
    let p = 50 in
    let snark_pool = T.Snark_pool.create () in
    let fee = Currency.Fee.zero in
    let logger = Logger.null () in
    Quickcheck.test gen_staged_ledger ~trials:100 ~f:(fun sl ->
        Async.Thread_safe.block_on_async_exn (fun () ->
            let open Deferred.Let_syntax in
            let%bind work_state = init_state sl logger in
            let rec go i =
              [%test_result: Bool.t]
                ~message:"Exceeded time expected to exhaust work" ~expect:true
                (i <= p) ;
              let stuff =
                Selection_method.work ~snark_pool ~fee ~logger work_state
              in
              match stuff with None -> return () | _ -> go (i + 1)
            in
            go 0 ) )

  let%test_unit "Failing to build a spec is an error in the monitor that the \
                 state was created in, if the best tip still has the job" =
    let module T = struct
      include T

      module Staged_ledger = struct
        include T.Staged_ledger

        let single_spec_of_job ~get_state:_ _ =
          Or_error.error_string "no spec for this job"
      end

      module Transition_frontier = struct
        type t = Staged_ledger.t ref

        type best_tip_view = T.Transition_frontier.best_tip_view

        let best_tip_pipe t = T.Transition_frontier.best_tip_pipe !t

        let best_tip_staged_ledger t = !t

        let get_protocol_state t = T.Transition_frontier.get_protocol_state !t
      end
    end in
    let module Lib = Work_lib.Make (T) in
    let module Selection_method = Make_selection_method (Lib) in
    let logger = Logger.null () in
    let gen_spec =
      Snark_work_lib.Work.Single.Spec.gen Int.quickcheck_generator Fee.gen
    in
    let test spec ~best_tip_has_job =
      let monitor = Monitor.create () in
      let error = Monitor.detach_and_get_next_error monitor in
      let frontier = ref [ spec ] in
      let%bind work_state =
        Scheduler.within' ~monitor (fun () ->
            let frontier_broadcast_pipe, writer = Broadcast_pipe.create None in
            let work_state = Lib.State.init ~frontier_broadcast_pipe ~logger in
            let%map () = Broadcast_pipe.Writer.write writer (Some frontier) in
            work_state )
      in
      if not best_tip_has_job then frontier := [] ;
      let%bind work =
        Monitor.try_with_or_error (fun () ->
            return
              (Selection_method.work ~snark_pool:(T.Snark_pool.create ())
                 ~fee:Fee.zero ~logger work_state ) )
      in
      assert (Option.is_none (Or_error.ok_exn work)) ;
      let%map () = Scheduler.yield_until_no_jobs_remain () in
      [%test_eq: bool] (Deferred.is_determined error) best_tip_has_job
    in
    Quickcheck.test gen_spec ~trials:1 ~f:(fun spec ->
        Async.Thread_safe.block_on_async_exn (fun () ->
            let%bind () = test spec ~best_tip_has_job:true in
            test spec ~best_tip_has_job:false ) )

  let gen_snark_pool (works : ('a, 'b) Lib.Work_spec.t One_or_two.t list) fee =
    let open Quickcheck.Generator.Let_syntax in
    let cheap_work_fee = Option.value_exn Fee.(sub fee one) in
    let expensive_work_fee = Option.value_exn Fee.(add fee one) in
    let snark_pool = T.Snark_pool.create () in
    let rec add_works = function
      | [] ->
          return ()
      | work :: rest ->
          let%bind fee =
            Quickcheck.Generator.of_list [ cheap_work_fee; expensive_work_fee ]
          in
          T.Snark_pool.add_snark snark_pool ~work ~fee ;
          add_works rest
    in
    let%map () =
      add_works (List.map ~f:(One_or_two.map ~f:Lib.Work_spec.statement) works)
    in
    snark_pool

  let%test_unit "selector shouldn't get work that it cannot outbid" =
    Backtrace.elide := false ;
    let my_fee = Currency.Fee.of_nanomina_int_exn 2 in
    let p = 50 in
    let logger = Logger.null () in
    let g =
      let open Quickcheck.Generator.Let_syntax in
      let%bind sl = gen_staged_ledger in
      let%map pool =
        gen_snark_pool
          (T.Staged_ledger.all_work_jobs sl)
          (Currency.Fee.of_nanomina_int_exn 2)
      in
      (sl, pool)
    in
    Quickcheck.test g
      ~sexp_of:
        [%sexp_of:
          (int, Fee.t) Lib.Work_spec.t list * Fee.t T.Snark_pool.Work.Table.t]
      ~trials:100 ~f:(fun (sl, snark_pool) ->
        Async.Thread_safe.block_on_async_exn (fun () ->
            let open Deferred.Let_syntax in
            let%bind work_state = init_state sl logger in
            let rec go i =
              [%test_result: Bool.t]
                ~message:"Exceeded time expected to exhaust work" ~expect:true
                (i <= p) ;
              let work =
                Selection_method.work ~snark_pool ~fee:my_fee work_state ~logger
              in
              match work with
              | None ->
                  return ()
              | Some job ->
                  [%test_result: Bool.t]
                    ~message:"Should not get any cheap jobs" ~expect:true
                    (Lib.For_tests.does_not_have_better_fee ~snark_pool
                       ~fee:my_fee
                       (One_or_two.map job ~f:Lib.Work_spec.statement) ) ;
                  go (i + 1)
            in
            go 0 ) )
end
