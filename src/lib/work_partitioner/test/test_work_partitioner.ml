open Core_kernel
open Async

let%test_unit "Overlapping requests share a pair of jobs from the selector" =
  let prover = Signature_lib.Public_key.Compressed.empty in
  let fee = Currency.Fee.zero in
  let sok_message = Mina_base.Sok_message.create ~fee ~prover in
  let merge =
    let statement =
      Quickcheck.random_value ~seed:(`Deterministic "work partitioner")
        Transaction_snark.Statement.gen
    in
    let proof =
      Ledger_proof.For_tests.Cached.mk_dummy_proof ~statement ~fee ~prover
    in
    Snark_work_lib.Work.Single.Spec.Merge (statement, proof, proof)
  in
  let partitioner =
    Work_partitioner.create ~reassignment_timeout:(Time.Span.of_hr 1.)
      ~logger:(Logger.null ())
      ~proof_cache_db:(Proof_cache_tag.For_tests.create_db ())
      ~signature_kind:Mina_signature_kind.Testnet
  in
  let selected = ref 0 in
  let work_from_selector () =
    incr selected ;
    let%map () = Scheduler.yield () in
    Some (`Two (merge, merge))
  in
  let request () =
    Work_partitioner.request_partitioned_work ~sok_message ~work_from_selector
      ~partitioner
  in
  Thread_safe.block_on_async_exn (fun () ->
      let%map first, second = Deferred.both (request ()) (request ()) in
      let is_job = function Some (Ok _) -> true | _ -> false in
      assert (is_job first && is_job second) ;
      [%test_eq: int] !selected 1 )
