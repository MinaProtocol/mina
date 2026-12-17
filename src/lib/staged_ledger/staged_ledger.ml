open Core_kernel
open Async
open Mina_base
open Mina_transaction
open Currency
open Signature_lib
module Ledger = Mina_ledger.Ledger
module Immutable_ledger = Mina_ledger.Immutable_ledger
module Mutable_ledger = Mina_ledger.Mutable_ledger
module Sparse_ledger = Mina_ledger.Sparse_ledger

(* TODO: measure these operations and tune accordingly *)
let transaction_application_scheduler_batch_size = 10

let option lab =
  Option.value_map ~default:(Or_error.error_string lab) ~f:(fun x -> Ok x)

let yield_result = Fn.compose (Deferred.map ~f:Result.return) Scheduler.yield

let yield_result_every ~n =
  Fn.compose
    (Deferred.map ~f:Result.return)
    (Staged.unstage @@ Scheduler.yield_every ~n)

module Pre_statement = struct
  type t =
    { partially_applied_transaction : Ledger.Transaction_partially_applied.t
    ; expected_status : Transaction_status.t
    ; accounts_accessed : Account_id.t list
    ; source_fee_excess : Fee_excess.t
    ; target_fee_excess : Fee_excess.t
    ; first_pass_ledger_witness : Sparse_ledger.t
    ; first_pass_ledger_source_hash : Ledger_hash.t
    ; first_pass_ledger_target_hash : Ledger_hash.t
    ; pending_coinbase_stack_source : Pending_coinbase.Stack_versioned.t
    ; pending_coinbase_stack_target : Pending_coinbase.Stack_versioned.t
    ; init_stack : Pending_coinbase.Stack_versioned.t
    }
end

module T = struct
  module Scan_state = Transaction_snark_scan_state
  module Pre_diff_info = Pre_diff_info

  module Staged_ledger_error = struct
    type t =
      | Non_zero_fee_excess of
          Scan_state.Space_partition.t * Transaction.t With_status.t list
      | Invalid_proofs of
          (Ledger_proof.t * Transaction_snark.Statement.t) list * Error.t
      | Couldn't_reach_verifier of Error.t
      | Pre_diff of Pre_diff_info.Error.t
      | Insufficient_work of string
      | Mismatched_statuses of
          Transaction.t With_status.t * Transaction_status.t
      | Invalid_public_key of Public_key.Compressed.t
      | ZkApps_exceed_limit of int * int
      | Unexpected of Error.t
    [@@deriving sexp_of]

    let to_string = function
      | Couldn't_reach_verifier e ->
          Format.asprintf
            !"The verifier could not be reached: %{sexp:Error.t}"
            e
      | Non_zero_fee_excess (partition, txns) ->
          Format.asprintf
            !"Fee excess is non-zero for the transactions: %{sexp: \
              Transaction.t With_status.t list} and the current queue with \
              slots partitioned as %{sexp: Scan_state.Space_partition.t} \n"
            txns partition
      | Pre_diff pre_diff_error ->
          Format.asprintf
            !"Pre_diff_info.Error error: %{sexp:Pre_diff_info.Error.t}"
            pre_diff_error
      | Invalid_proofs (ts, err) ->
          Format.asprintf
            !"Verification failed for proofs with (statement, work_id): \
              %{sexp: (Transaction_snark.Statement.t * int) list}\n\
              Error:\n\
              %s"
            (List.map ts ~f:(fun (_p, s) ->
                 (s, Transaction_snark.Statement.hash s) ) )
            (Yojson.Safe.pretty_to_string (Error_json.error_to_yojson err))
      | Insufficient_work str ->
          str
      | Mismatched_statuses (transaction, status) ->
          Format.asprintf
            !"Got a different status %{sexp: Transaction_status.t} when \
              applying the transaction %{sexp: Transaction.t With_status.t}"
            status transaction
      | Invalid_public_key pk ->
          Format.asprintf
            !"A transaction contained an invalid public key %{sexp: \
              Public_key.Compressed.t}"
            pk
      | ZkApps_exceed_limit (count, limit) ->
          Format.asprintf
            !"There are %{sexp: int} ZkApps in the block when there is a \
              configured limit of %{sexp: int}"
            count limit
      | Unexpected e ->
          Error.to_string_hum e

    let to_error = Fn.compose Error.of_string to_string
  end

  let to_staged_ledger_or_error = function
    | Ok a ->
        Ok a
    | Error e ->
        Error (Staged_ledger_error.Unexpected e)

  let verify_proofs ~logger ~verifier proofs =
    let statements () =
      `List
        (List.map proofs ~f:(fun (_, s) ->
             Transaction_snark.Statement.to_yojson s ) )
    in
    let log_error err_str ~metadata =
      [%log warn]
        ~metadata:
          ( [ ("statements", statements ()); ("error", `String err_str) ]
          @ metadata )
        "Invalid transaction snark for statement $statement: $error" ;
      Deferred.return (Or_error.error_string err_str)
    in
    if
      List.exists proofs ~f:(fun (proof, statement) ->
          not
            (Transaction_snark.Statement.equal
               (Ledger_proof.statement proof)
               statement ) )
    then
      log_error "Statement and proof do not match"
        ~metadata:
          [ ( "statements_from_proof"
            , `List
                (List.map proofs ~f:(fun (p, _) ->
                     Transaction_snark.Statement.to_yojson
                       (Ledger_proof.statement p) ) ) )
          ]
    else
      let start = Time.now () in
      match%map
        Verifier.verify_transaction_snarks verifier
          (List.map proofs ~f:(fun (proof, _) -> proof))
      with
      | Ok b ->
          let time_ms = Time.abs_diff (Time.now ()) start |> Time.Span.to_ms in
          if Logger.would_log logger Logger.Level.Trace then
            [%log trace]
              ~metadata:
                [ ( "work_id"
                  , `List
                      (List.map proofs ~f:(fun (_, s) ->
                           `Int (Transaction_snark.Statement.hash s) ) ) )
                ; ("time", `Float time_ms)
                ]
              "Verification in apply_diff for work $work_id took $time ms" ;
          Ok b
      | Error e ->
          [%log fatal]
            ~metadata:
              [ ( "statement"
                , `List
                    (List.map proofs ~f:(fun (_, s) ->
                         Transaction_snark.Statement.to_yojson s ) ) )
              ; ("error", Error_json.error_to_yojson e)
              ]
            "Verifier error when checking transaction snark for statement \
             $statement: $error" ;
          Error e

  let map_opt xs ~f =
    with_return (fun { return } ->
        Some
          (List.map xs ~f:(fun x ->
               match f x with Some y -> y | None -> return None ) ) )

  let verify ~logger ~verifier job_msg_proofs =
    let%bind.Deferred.Result proof_statement_msgs =
      map_opt job_msg_proofs ~f:(fun (job, _msg, proof) ->
          Option.map (Scan_state.statement_of_job job) ~f:(fun s -> (proof, s)) )
      |> function
      | None ->
          Deferred.return
            ( Or_error.error_string "Error creating statement from job"
            |> to_staged_ledger_or_error )
      | Some proof_statement_msgs ->
          Deferred.Result.return proof_statement_msgs
    in
    let%bind.Deferred.Result () =
      Deferred.return @@ Result.all_unit
      @@ List.map job_msg_proofs ~f:(fun (_, msg, proof) ->
             if
               Sok_message.Digest.equal
                 (Ledger_proof.sok_digest proof)
                 (Sok_message.digest msg)
             then Ok ()
             else
               Error
                 (Staged_ledger_error.Invalid_proofs
                    ( proof_statement_msgs
                    , Error.of_string
                        "proof's sok message digest does not match the sok \
                         message" ) ) )
    in
    match%map verify_proofs ~logger ~verifier proof_statement_msgs with
    | Ok (Ok ()) ->
        Ok ()
    | Ok (Error err) ->
        Error (Staged_ledger_error.Invalid_proofs (proof_statement_msgs, err))
    | Error e ->
        Error (Couldn't_reach_verifier e)

  module Statement_scanner = struct
    include Scan_state.Make_statement_scanner (struct
      type t = unit

      let verify ~verifier:() _proofs = Deferred.Or_error.return (Ok ())
    end)
  end

  module Statement_scanner_proof_verifier = struct
    type t = { logger : Logger.t; verifier : Verifier.t }

    let verify ~verifier:{ logger; verifier } ts =
      verify_proofs ~logger ~verifier
        (List.map ts
           ~f:(fun ({ data = proof; _ } : Scan_state.Ledger_proof_with_hash.t)
              ->
             ( Ledger_proof.Cached.read_proof_from_disk proof
             , Ledger_proof.Cached.statement proof ) ) )
  end

  module Statement_scanner_with_proofs =
    Scan_state.Make_statement_scanner (Statement_scanner_proof_verifier)

  type t =
    { scan_state : Scan_state.t
    ; ledger :
        (* Invariant: this is the ledger after having applied all the
            transactions in the above state. *)
        Ledger.attached_mask
    ; constraint_constants : Genesis_constants.Constraint_constants.t
    ; pending_coinbase_collection : Pending_coinbase.t
    ; snarked_ledgers_below : Immutable_ledger.t list
    }

  let scan_state { scan_state; _ } = scan_state

  let snarked_ledgers_below { snarked_ledgers_below; _ } = snarked_ledgers_below

  let all_work_pairs t
      ~(get_state : State_hash.t -> Mina_state.Protocol_state.value Or_error.t)
      =
    Scan_state.all_work_pairs t.scan_state ~get_state

  module Available_job = Scan_state.Available_job

  let all_work_jobs t = Scan_state.all_work_jobs t.scan_state

  let single_spec_of_job = Scan_state.single_spec_of_job

  let statement_of_job = Scan_state.statement_of_job

  let job_transaction = Scan_state.job_transaction

  let all_work_statements_exn t =
    Scan_state.all_work_statements_exn t.scan_state

  let pending_coinbase_collection { pending_coinbase_collection; _ } =
    pending_coinbase_collection

  (*The register values a base statement carries forward from the one before
    it, as opposed to those that follow from the ledger or the transaction.*)
  module Carried_registers = struct
    type t =
      { total_currency : Currency.Amount.t
      ; ledger_after_coinbase : Frozen_ledger_hash.t
      ; total_supply_after_coinbase : Currency.Amount.t
      ; blockchain_snarked_up_to_height : Mina_numbers.Length.t
      }

    let of_registers (r : Mina_state.Registers.Value.t) =
      { total_currency = r.total_currency
      ; ledger_after_coinbase = r.ledger_after_coinbase
      ; total_supply_after_coinbase = r.total_supply_after_coinbase
      ; blockchain_snarked_up_to_height = r.blockchain_snarked_up_to_height
      }
  end

  let verify_scan_state_after_apply ~constraint_constants
      ~pending_coinbase_stack ~first_pass_ledger_end ~second_pass_ledger_end
      ~(carried_end : Carried_registers.t) (scan_state : Scan_state.t) =
    let error_prefix =
      "Error verifying the parallel scan state after applying the diff."
    in
    let registers_end : _ Mina_state.Registers.t =
      { first_pass_ledger = first_pass_ledger_end
      ; second_pass_ledger = second_pass_ledger_end
      ; local_state = Mina_state.Local_state.empty ()
      ; pending_coinbase_stack
      ; fee_excess = Fee_excess.zero
      ; total_currency = carried_end.total_currency
      ; ledger_after_coinbase = carried_end.ledger_after_coinbase
      ; total_supply_after_coinbase = carried_end.total_supply_after_coinbase
      ; blockchain_snarked_up_to_height =
          carried_end.blockchain_snarked_up_to_height
      }
    in
    let statement_check = `Partial in
    let last_proof_statement =
      Option.map ~f:Ledger_proof.Cached.statement
        (Scan_state.latest_ledger_proof scan_state)
    in
    Statement_scanner.check_invariants ~constraint_constants scan_state
      ~statement_check ~verifier:() ~error_prefix ~registers_end
      ~last_proof_statement

  (*What the scan state ends at: there is no independent source for these
    outside the proofs themselves, so they are read back from the scan state.
    What verifies them is the chaining between statements in [scan_statement]
    and, at the block level, the blockchain snark tying the emitted proof's
    source to the consensus total currency.*)
  let scan_state_carried_registers ~default scan_state =
    match Scan_state.latest_target_registers scan_state with
    | Some r ->
        Carried_registers.of_registers r
    | None ->
        (*An empty scan state has no statement to read these from. It also means
          there are no pending transactions, so the staged ledger is the snarked
          ledger and what the caller already has is right.*)
        default

  (* The stack of the newest scan state tree that holds transactions. When the
     scan state has just allocated a tree, that tree's stack is still empty
     and the previous one is the newest with transactions. *)
  let newest_pending_coinbase_stack ~constraint_constants ~scan_state
      pending_coinbase_collection =
    if Scan_state.next_on_new_tree scan_state then
      Pending_coinbase.previous_stack
        ~ring_size:
          (Genesis_constants.Constraint_constants.pending_coinbase_ring_size
             constraint_constants )
        pending_coinbase_collection
    else Pending_coinbase.current_stack pending_coinbase_collection

  let of_scan_state_and_ledger ~logger
      ~(constraint_constants : Genesis_constants.Constraint_constants.t)
      ~verifier ~last_proof_statement ~ledger ~scan_state
      ~pending_coinbase_collection ~get_state ~first_pass_ledger_target =
    let open Deferred.Or_error.Let_syntax in
    let t =
      { ledger
      ; scan_state
      ; constraint_constants
      ; pending_coinbase_collection
      ; snarked_ledgers_below = []
      }
    in
    let%bind pending_coinbase_stack =
      newest_pending_coinbase_stack ~constraint_constants ~scan_state
        pending_coinbase_collection
      |> Deferred.return
    in
    let%bind () =
      Statement_scanner_with_proofs.check_invariants ~constraint_constants
        ~logger scan_state ~statement_check:(`Full get_state)
        ~verifier:{ Statement_scanner_proof_verifier.logger; verifier }
        ~error_prefix:"Staged_ledger.of_scan_state_and_ledger"
        ~last_proof_statement
        ~registers_end:
          (let ({ total_currency
                ; ledger_after_coinbase
                ; total_supply_after_coinbase
                ; blockchain_snarked_up_to_height
                }
                 : Carried_registers.t ) =
             scan_state_carried_registers scan_state
               ~default:
                 (Option.value_map last_proof_statement
                    ~default:
                      { Carried_registers.blockchain_snarked_up_to_height =
                          Mina_numbers.Length.zero
                      ; total_currency = Currency.Amount.zero
                      ; ledger_after_coinbase = first_pass_ledger_target
                      ; total_supply_after_coinbase = Currency.Amount.zero
                      } ~f:(fun (stmt : Transaction_snark.Statement.t) ->
                      Carried_registers.of_registers stmt.target ) )
           in
           { local_state = Mina_state.Local_state.empty ()
           ; fee_excess = Fee_excess.zero
           ; total_currency
           ; ledger_after_coinbase
           ; total_supply_after_coinbase
           ; blockchain_snarked_up_to_height
           ; first_pass_ledger = first_pass_ledger_target
           ; second_pass_ledger =
               Frozen_ledger_hash.of_ledger_hash (Ledger.merkle_root ledger)
           ; pending_coinbase_stack
           } )
    in
    return t

  let of_scan_state_and_ledger_unchecked
      ~(constraint_constants : Genesis_constants.Constraint_constants.t) ~logger
      ~last_proof_statement ~ledger ~scan_state ~pending_coinbase_collection
      ~first_pass_ledger_target =
    let open Deferred.Or_error.Let_syntax in
    (* TODO consider removing the invariants check *)
    let%bind pending_coinbase_stack =
      newest_pending_coinbase_stack ~constraint_constants ~scan_state
        pending_coinbase_collection
      |> Deferred.return
    in
    let%bind () =
      Statement_scanner.check_invariants ~constraint_constants ~logger
        scan_state ~statement_check:`Partial ~verifier:()
        ~error_prefix:"Staged_ledger.of_scan_state_and_ledger"
        ~last_proof_statement
        ~registers_end:
          (let ({ total_currency
                ; ledger_after_coinbase
                ; total_supply_after_coinbase
                ; blockchain_snarked_up_to_height
                }
                 : Carried_registers.t ) =
             scan_state_carried_registers scan_state
               ~default:
                 (Option.value_map last_proof_statement
                    ~default:
                      { Carried_registers.blockchain_snarked_up_to_height =
                          Mina_numbers.Length.zero
                      ; total_currency = Currency.Amount.zero
                      ; ledger_after_coinbase = first_pass_ledger_target
                      ; total_supply_after_coinbase = Currency.Amount.zero
                      } ~f:(fun (stmt : Transaction_snark.Statement.t) ->
                      Carried_registers.of_registers stmt.target ) )
           in
           { local_state = Mina_state.Local_state.empty ()
           ; fee_excess = Fee_excess.zero
           ; total_currency
           ; ledger_after_coinbase
           ; total_supply_after_coinbase
           ; blockchain_snarked_up_to_height
           ; first_pass_ledger = first_pass_ledger_target
           ; second_pass_ledger =
               Frozen_ledger_hash.of_ledger_hash (Ledger.merkle_root ledger)
           ; pending_coinbase_stack
           } )
    in
    return
      { ledger
      ; scan_state
      ; constraint_constants
      ; pending_coinbase_collection
      ; snarked_ledgers_below = []
      }

  let of_scan_state_pending_coinbases_and_snarked_ledger' ~constraint_constants
      ~pending_coinbases ~scan_state ~snarked_ledger ~expected_merkle_root
      ~get_state ~signature_kind f =
    let open Deferred.Or_error.Let_syntax in
    let apply_first_pass =
      Ledger.apply_transaction_first_pass ~signature_kind ~constraint_constants
    in
    let apply_second_pass = Ledger.apply_transaction_second_pass in
    let base = Immutable_ledger.unsafe_of_ledger snarked_ledger in
    let layer = ref (Mutable_ledger.create ~parent:base) in
    let snarked_ledgers_below = ref [ base ] in
    let end_layer () =
      let snarked_ledger = Mutable_ledger.freeze ~loc:__LOC__ !layer in
      snarked_ledgers_below := snarked_ledger :: !snarked_ledgers_below ;
      layer := Mutable_ledger.create ~parent:snarked_ledger ;
      Mutable_ledger.unsafe_to_ledger !layer
    in
    let%bind (`First_pass_ledger_hash first_pass_ledger_target) =
      Scan_state.get_staged_ledger_in_layers_async
        ~async_batch_size:transaction_application_scheduler_batch_size
        ~ledger:(Mutable_ledger.unsafe_to_ledger !layer)
        ~end_layer ~get_protocol_state:get_state ~apply_first_pass
        ~apply_second_pass ~signature_kind scan_state
    in
    let ledger =
      Immutable_ledger.unsafe_to_ledger
        (Mutable_ledger.freeze ~loc:__LOC__ !layer)
    in
    let staged_ledger_hash = Ledger.merkle_root ledger in
    let%bind () =
      Deferred.return
      @@ Result.ok_if_true
           (Ledger_hash.equal expected_merkle_root staged_ledger_hash)
           ~error:
             (Error.createf
                !"Mismatching merkle root Expected:%{sexp:Ledger_hash.t} \
                  Got:%{sexp:Ledger_hash.t}"
                expected_merkle_root staged_ledger_hash )
    in
    let last_proof_statement =
      Scan_state.latest_ledger_proof scan_state
      |> Option.map ~f:Ledger_proof.Cached.statement
    in
    let%map t =
      f ~constraint_constants ~last_proof_statement ~ledger ~scan_state
        ~pending_coinbase_collection:pending_coinbases ~first_pass_ledger_target
    in
    { t with snarked_ledgers_below = List.rev !snarked_ledgers_below }

  (* Used in bootstrap (to verify data received from network)
     Consider changing types to work on stable scan state
  *)
  let of_scan_state_pending_coinbases_and_snarked_ledger ~logger
      ~constraint_constants ~verifier ~scan_state ~snarked_ledger
      ~snarked_local_state:_ ~expected_merkle_root ~pending_coinbases ~get_state
      ~signature_kind =
    of_scan_state_pending_coinbases_and_snarked_ledger' ~constraint_constants
      ~pending_coinbases ~scan_state ~snarked_ledger ~expected_merkle_root
      ~get_state ~signature_kind
      (of_scan_state_and_ledger ~logger ~get_state ~verifier)

  (* Used in loading the root from disk *)
  let of_scan_state_pending_coinbases_and_snarked_ledger_unchecked
      ~constraint_constants ~logger ~scan_state ~snarked_ledger
      ~snarked_local_state:_ ~expected_merkle_root ~pending_coinbases ~get_state
      ~signature_kind =
    of_scan_state_pending_coinbases_and_snarked_ledger' ~constraint_constants
      ~pending_coinbases ~scan_state ~snarked_ledger ~expected_merkle_root
      ~get_state ~signature_kind
      (of_scan_state_and_ledger_unchecked ~logger)

  let of_stable ~logger ~constraint_constants ~signature_kind ~proof_cache_db
      ~check ~snarked_ledger ~expected_hash ~protocol_states ~pending_coinbases
      stable_scan_state =
    let open Deferred.Or_error.Let_syntax in
    let expected_merkle_root = Staged_ledger_hash.ledger_hash expected_hash in
    let%bind () =
      match check with
      | `Trusted ->
          return ()
      | `Untrusted _ ->
          let hash =
            Staged_ledger_hash.of_aux_ledger_and_coinbase_hash
              (Scan_state.Stable.Latest.hash stable_scan_state)
              expected_merkle_root pending_coinbases
          in
          if Staged_ledger_hash.equal hash expected_hash then return ()
          else
            Deferred.Or_error.error "Mismatching staged ledger hash"
              (`Expected expected_hash, `Got hash)
              [%sexp_of:
                [ `Expected of Staged_ledger_hash.t ]
                * [ `Got of Staged_ledger_hash.t ]]
    in
    let scan_state =
      Scan_state.write_all_proofs_to_disk ~signature_kind ~proof_cache_db
        stable_scan_state
    in
    let%bind () =
      match check with
      | `Trusted ->
          return ()
      | `Untrusted _ ->
          Scan_state.check_required_protocol_states scan_state ~protocol_states
          |> Or_error.ignore_m |> Deferred.return
    in
    let%bind protocol_states =
      List.map protocol_states ~f:(fun state ->
          (State_hash.With_state_hashes.state_hash state, With_hash.data state) )
      |> State_hash.Map.of_alist_or_error |> Deferred.return
    in
    let get_state hash =
      Map.find protocol_states hash
      |> Result.of_option
           ~error:
             (Error.createf
                !"Protocol state (for scan state transactions) for \
                  %{sexp:State_hash.t} not found"
                hash )
    in
    of_scan_state_pending_coinbases_and_snarked_ledger' ~constraint_constants
      ~pending_coinbases ~scan_state ~snarked_ledger ~expected_merkle_root
      ~get_state ~signature_kind
      ( match check with
      | `Trusted ->
          of_scan_state_and_ledger_unchecked ~logger
      | `Untrusted verifier ->
          of_scan_state_and_ledger ~logger ~get_state ~verifier )

  let copy
      { scan_state
      ; ledger
      ; constraint_constants
      ; pending_coinbase_collection
      ; snarked_ledgers_below
      } =
    let new_mask = Ledger.Mask.create ~depth:(Ledger.depth ledger) () in
    { scan_state
    ; ledger = Ledger.register_mask ledger new_mask
    ; constraint_constants
    ; pending_coinbase_collection
    ; snarked_ledgers_below
    }

  let hash
      { scan_state
      ; ledger
      ; constraint_constants = _
      ; pending_coinbase_collection
      ; snarked_ledgers_below = _
      } : Staged_ledger_hash.t =
    Staged_ledger_hash.of_aux_ledger_and_coinbase_hash
      (Scan_state.hash scan_state)
      (Ledger.merkle_root ledger)
      pending_coinbase_collection

  let ledger { ledger; _ } = ledger

  let create_exn ~constraint_constants ~ledger : t =
    { scan_state = Scan_state.empty ~constraint_constants ()
    ; ledger
    ; constraint_constants
    ; pending_coinbase_collection =
        Pending_coinbase.create
          ~depth:constraint_constants.pending_coinbase_depth
          ~ring_size:
            (Genesis_constants.Constraint_constants.pending_coinbase_ring_size
               constraint_constants )
          ()
        |> Or_error.ok_exn
    ; snarked_ledgers_below = []
    }

  let replace_ledger_exn t ledger =
    [%test_result: Ledger_hash.t]
      ~message:"Cannot replace ledger since merkle_root differs"
      ~expect:(Ledger.merkle_root t.ledger)
      (Ledger.merkle_root ledger) ;
    { t with ledger }

  let sum_fees xs ~f =
    with_return (fun { return } ->
        Ok
          (List.fold ~init:Fee.zero xs ~f:(fun acc x ->
               match Fee.add acc (f x) with
               | None ->
                   return (Or_error.error_string "Fee overflow")
               | Some res ->
                   res ) ) )

  let working_stack pending_coinbase_collection =
    to_staged_ledger_or_error
      (Pending_coinbase.current_stack pending_coinbase_collection)

  let push_coinbase current_stack ~block (t : Transaction.t) =
    match t with
    | Coinbase c ->
        Pending_coinbase.Stack.push_coinbase c ~block current_stack
    | _ ->
        current_stack

  let push_state current_stack state_body_hash global_slot =
    Pending_coinbase.Stack.push_state state_body_hash global_slot current_stack

  module Stack_state_with_init_stack = struct
    type t =
      { pc : Transaction_snark.Pending_coinbase_stack_state.t
      ; init_stack : Pending_coinbase.Stack.t
      }
  end

  let coinbase_amount ~supercharge_coinbase
      ~(constraint_constants : Genesis_constants.Constraint_constants.t) =
    if supercharge_coinbase then
      Currency.Amount.scale constraint_constants.coinbase_amount
        constraint_constants.supercharged_coinbase_factor
    else Some constraint_constants.coinbase_amount

  let apply_single_transaction_first_pass ~constraint_constants ~global_slot
      ~signature_kind ~(source_fee_excess : Fee_excess.t) ledger
      (pending_coinbase_stack_state : Stack_state_with_init_stack.t)
      txn_with_status (txn_state_view : Zkapp_precondition.Protocol_state.View.t)
      :
      ( Pre_statement.t * Stack_state_with_init_stack.t
      , Staged_ledger_error.t )
      Result.t =
    let open Result.Let_syntax in
    let txn = With_status.data txn_with_status in
    let expected_status = With_status.status txn_with_status in
    (* TODO: for zkapps, we should actually narrow this by segments *)
    let accounts_accessed = Transaction.accounts_referenced txn in
    let%bind fee_excess =
      to_staged_ledger_or_error (Transaction.fee_excess txn)
    in
    (*The fee excess is a register threaded through the base statements, so this
      transaction's fees accumulate into the excess it starts from.*)
    let%bind target_fee_excess =
      to_staged_ledger_or_error
        (Fee_excess.combine source_fee_excess fee_excess)
    in
    let source_ledger_hash = Ledger.merkle_root ledger in
    let ledger_witness =
      O1trace.sync_thread "create_ledger_witness" (fun () ->
          Sparse_ledger.of_ledger_subset_exn ledger accounts_accessed )
    in
    (*A coinbase's push is deferred to the second pass, where the ledger it
      leaves behind is known. Nothing in the block follows it, so no later
      transaction reads the value it would have advanced here.*)
    let pending_coinbase_target = pending_coinbase_stack_state.pc.target in
    let new_init_stack = pending_coinbase_stack_state.init_stack in
    let%map partially_applied_transaction =
      to_staged_ledger_or_error
        (Ledger.apply_transaction_first_pass ~signature_kind
           ~constraint_constants ~global_slot ~txn_state_view ledger txn )
    in
    let target_ledger_hash = Ledger.merkle_root ledger in
    ( { Pre_statement.partially_applied_transaction
      ; expected_status
      ; accounts_accessed
      ; source_fee_excess
      ; target_fee_excess
      ; first_pass_ledger_witness = ledger_witness
      ; first_pass_ledger_source_hash = source_ledger_hash
      ; first_pass_ledger_target_hash = target_ledger_hash
      ; pending_coinbase_stack_source = pending_coinbase_stack_state.pc.source
      ; pending_coinbase_stack_target = pending_coinbase_target
      ; init_stack = pending_coinbase_stack_state.init_stack
      }
    , { Stack_state_with_init_stack.pc =
          { source = pending_coinbase_target; target = pending_coinbase_target }
      ; init_stack = new_init_stack
      } )

  let apply_single_transaction_second_pass ~constraint_constants
      ~connecting_ledger ledger state_and_body_hash ~global_slot
      ~blockchain_length ~(carried : Carried_registers.t)
      (pre_stmt : Pre_statement.t) =
    let open Result.Let_syntax in
    let empty_local_state = Mina_state.Local_state.empty () in
    let second_pass_ledger_source_hash = Ledger.merkle_root ledger in
    let ledger_witness =
      O1trace.sync_thread "create_ledger_witness" (fun () ->
          (* TODO: for zkapps, we should actually narrow this by segments *)
          Sparse_ledger.of_ledger_subset_exn ledger pre_stmt.accounts_accessed )
    in
    let%bind applied_txn =
      to_staged_ledger_or_error
        (Ledger.apply_transaction_second_pass ledger
           pre_stmt.partially_applied_transaction )
    in
    let second_pass_ledger_target_hash = Ledger.merkle_root ledger in
    let%bind supply_increase =
      to_staged_ledger_or_error
        (Mina_transaction_logic.Transaction_applied.supply_increase
           ~constraint_constants applied_txn )
    in
    (*The total currency is a register threaded through the base statements, so
      this transaction's supply increase accumulates into the total it starts
      from.*)
    let%bind target_total_currency =
      match
        Currency.Amount.add_signed_flagged carried.total_currency
          supply_increase
      with
      | total, `Overflow false ->
          return total
      | _, `Overflow true ->
          to_staged_ledger_or_error
            (Or_error.error_string "Total currency out of range")
    in
    (*A coinbase moves the recorded post-coinbase state on to where this
      transition ends; anything else carries it through.*)
    let is_coinbase =
      match
        Mina_transaction_logic.Transaction_applied.transaction applied_txn
      with
      | Mina_transaction.Transaction.Coinbase _ ->
          true
      | Command _ | Fee_transfer _ ->
          false
    in
    let target_ledger_after_coinbase =
      if is_coinbase then second_pass_ledger_target_hash
      else carried.ledger_after_coinbase
    in
    let target_total_supply_after_coinbase =
      if is_coinbase then target_total_currency
      else carried.total_supply_after_coinbase
    in
    (*The height a coinbase records is the one of the block it ends, so the
      snarked state says how far the chain it covers reaches. That is one
      beyond the protocol state the block was built on.*)
    let target_blockchain_snarked_up_to_height =
      if is_coinbase then Mina_numbers.Length.succ blockchain_length
      else carried.blockchain_snarked_up_to_height
    in
    (*A coinbase records what its block asserts about itself: its height, the
      ledger it staged, and the supply it leaves in circulation. Each is the
      value a register takes at this same coinbase, so the stack binds the
      registers to what the block claimed.*)
    let pending_coinbase_stack_target =
      let block : Pending_coinbase.Block_commitment.t =
        { height = target_blockchain_snarked_up_to_height
        ; staged_ledger_hash =
            (target_ledger_after_coinbase :> Snark_params.Tick.Field.t)
        ; total_supply = target_total_supply_after_coinbase
        }
      in
      push_coinbase pre_stmt.pending_coinbase_stack_target ~block
        (Mina_transaction_logic.Transaction_applied.transaction applied_txn)
    in
    let%map () =
      let actual_status = Ledger.status_of_applied applied_txn in
      if Transaction_status.equal pre_stmt.expected_status actual_status then
        return ()
      else
        let txn_with_expected_status =
          { With_status.data =
              Mina_transaction_logic.Transaction_applied.transaction applied_txn
          ; status = pre_stmt.expected_status
          }
        in
        Error
          (Staged_ledger_error.Mismatched_statuses
             (txn_with_expected_status, actual_status) )
    in
    let statement =
      { Mina_wire_types.Mina_state_snarked_ledger_state.Poly.V3.source =
          { first_pass_ledger = pre_stmt.first_pass_ledger_source_hash
          ; second_pass_ledger = second_pass_ledger_source_hash
          ; pending_coinbase_stack = pre_stmt.pending_coinbase_stack_source
          ; local_state = empty_local_state
          ; fee_excess = pre_stmt.source_fee_excess
          ; total_currency = carried.total_currency
          ; ledger_after_coinbase = carried.ledger_after_coinbase
          ; total_supply_after_coinbase = carried.total_supply_after_coinbase
          ; blockchain_snarked_up_to_height =
              carried.blockchain_snarked_up_to_height
          }
      ; target =
          { first_pass_ledger = pre_stmt.first_pass_ledger_target_hash
          ; second_pass_ledger = second_pass_ledger_target_hash
          ; pending_coinbase_stack = pending_coinbase_stack_target
          ; local_state = empty_local_state
          ; fee_excess = pre_stmt.target_fee_excess
          ; total_currency = target_total_currency
          ; ledger_after_coinbase = target_ledger_after_coinbase
          ; total_supply_after_coinbase = target_total_supply_after_coinbase
          ; blockchain_snarked_up_to_height =
              target_blockchain_snarked_up_to_height
          }
      ; connecting_ledger_left = connecting_ledger
      ; connecting_ledger_right = connecting_ledger
      ; sok_digest = ()
      }
    in
    ( pending_coinbase_stack_target
    , Scan_state.Transaction_with_witness.create
        ~transaction_with_status:
          (Mina_transaction_logic.Transaction_applied.transaction_with_status
             applied_txn )
        ~state_hash:state_and_body_hash
        ~first_pass_ledger_witness:pre_stmt.first_pass_ledger_witness
        ~second_pass_ledger_witness:ledger_witness
        ~init_stack:pre_stmt.init_stack ~statement
        ~block_global_slot:global_slot
    , Mina_transaction_logic.Transaction_applied.new_accounts applied_txn )

  let apply_transactions_first_pass ~yield ~constraint_constants ~global_slot
      ~signature_kind ~init_fee_excess ledger init_pending_coinbase_stack_state
      ts current_state_view =
    let open Deferred.Result.Let_syntax in
    let apply ~source_fee_excess pending_coinbase_stack_state txn =
      match
        List.find (Transaction.public_keys txn.With_status.data) ~f:(fun pk ->
            Option.is_none (Signature_lib.Public_key.decompress pk) )
      with
      | Some pk ->
          Error (Staged_ledger_error.Invalid_public_key pk)
      | None ->
          apply_single_transaction_first_pass ~constraint_constants ~global_slot
            ~signature_kind ~source_fee_excess ledger
            pending_coinbase_stack_state txn current_state_view
    in
    let%map res_rev, pending_coinbase_stack_state, _fee_excess =
      Mina_stdlib.Deferred.Result.List.fold ts
        ~init:([], init_pending_coinbase_stack_state, init_fee_excess)
        ~f:(fun (acc, pending_coinbase_stack_state, source_fee_excess) t ->
          let%bind pre_witness, pending_coinbase_stack_state' =
            Deferred.return
              (apply ~source_fee_excess pending_coinbase_stack_state t)
          in
          let%map () = yield () in
          ( pre_witness :: acc
          , pending_coinbase_stack_state'
          , pre_witness.Pre_statement.target_fee_excess ) )
    in
    (List.rev res_rev, pending_coinbase_stack_state.pc.target)

  let apply_transactions_second_pass ~constraint_constants ~yield ~global_slot
      ~init_carried ~blockchain_length ~init_pending_coinbase_stack ledger
      state_and_body_hash pre_stmts =
    let open Deferred.Result.Let_syntax in
    let connecting_ledger = Ledger.merkle_root ledger in
    let%map res_rev, carried_end, pending_coinbase_stack =
      Mina_stdlib.Deferred.Result.List.fold pre_stmts
        ~init:([], init_carried, init_pending_coinbase_stack)
        ~f:(fun (acc, carried, _) pre_stmt ->
          let%bind result =
            apply_single_transaction_second_pass ~constraint_constants
              ~connecting_ledger ~global_slot ~blockchain_length ~carried ledger
              state_and_body_hash pre_stmt
            |> Deferred.return
          in
          let%map () = yield () in
          let pending_coinbase_stack, txn_with_witness, new_accounts = result in
          ( (txn_with_witness, new_accounts) :: acc
          , Carried_registers.of_registers
              txn_with_witness.Scan_state.Transaction_with_witness.statement
                .target
          , pending_coinbase_stack ) )
    in
    (List.rev res_rev, carried_end, pending_coinbase_stack)

  let update_ledger_and_get_statements ~constraint_constants ~global_slot
      ~signature_kind ~init_carried ledger current_stack tss current_state_view
      state_and_body_hash =
    let open Deferred.Result.Let_syntax in
    let state_body_hash = snd state_and_body_hash in
    let ts, ts_opt = tss in
    let apply_first_pass ~init_fee_excess working_stack ts ledger =
      let working_stack_with_state =
        push_state working_stack state_body_hash global_slot
      in
      let init_pending_coinbase_stack_state : Stack_state_with_init_stack.t =
        { pc = { source = working_stack; target = working_stack_with_state }
        ; init_stack = working_stack
        }
      in
      apply_transactions_first_pass ~constraint_constants ~global_slot
        ~init_fee_excess
        (Mutable_ledger.unsafe_to_ledger ledger)
        init_pending_coinbase_stack_state ts current_state_view
    in
    (*The excess a partition ends with is the one the next partition starts
      from. A block that spans the boundary leaves a non-zero excess behind it,
      to be settled by the coinbase in the partition that follows.*)
    let end_fee_excess pre_stmts ~default =
      Option.value_map (List.last pre_stmts) ~default
        ~f:(fun (p : Pre_statement.t) -> p.target_fee_excess)
    in
    let yield =
      yield_result_every ~n:transaction_application_scheduler_batch_size
    in
    (*If the block completes a tree, the tree's proof targets the ledger as of
      its latest coinbase. A coinbase is a block's last transaction, so that is
      the ledger before this block when its coinbase falls in the next tree,
      and the ledger after it otherwise.*)
    let coinbase_in_next_tree =
      match ts_opt with Some (_ :: _) -> true | Some [] | None -> false
    in
    let first, ledger =
      if coinbase_in_next_tree then
        let first = Mutable_ledger.freeze ~loc:__LOC__ ledger in
        (Some first, Mutable_ledger.create ~parent:first)
      else (None, ledger)
    in
    let%bind pre_stmts1, updated_stack1 =
      apply_first_pass ~yield ~signature_kind ~init_fee_excess:Fee_excess.zero
        current_stack ts ledger
    in
    let%bind pre_stmts2, updated_stack2 =
      match ts_opt with
      | None ->
          return ([], updated_stack1)
      | Some ts ->
          let current_stack2 = Pending_coinbase.Stack.empty in
          apply_first_pass ~yield ~signature_kind
            ~init_fee_excess:
              (end_fee_excess pre_stmts1 ~default:Fee_excess.zero)
            current_stack2 ts ledger
    in
    let first_pass_ledger_end = Mutable_ledger.merkle_root ledger in
    let second_has_data = not (List.is_empty pre_stmts2) in
    let%map txns_with_witnesses, carried_end, pending_coinbase_stack_end =
      apply_transactions_second_pass ~constraint_constants ~yield ~global_slot
        ~init_carried
        ~blockchain_length:
          current_state_view
            .Zkapp_precondition.Protocol_state.Poly.blockchain_length
        ~init_pending_coinbase_stack:
          (if second_has_data then updated_stack2 else updated_stack1)
        (Mutable_ledger.unsafe_to_ledger ledger)
        state_and_body_hash (pre_stmts1 @ pre_stmts2)
    in
    (*The coinbase is the block's last transaction, so the stack the second
      pass ends with is the one for whichever partition carries it. The other
      partition never sees a coinbase, so its first-pass value already stands.*)
    let updated_stack1, updated_stack2 =
      if second_has_data then (updated_stack1, pending_coinbase_stack_end)
      else (pending_coinbase_stack_end, pending_coinbase_stack_end)
    in
    let layers =
      match first with
      | Some first ->
          (first, Mutable_ledger.freeze ~loc:__LOC__ ledger)
      | None ->
          let first = Mutable_ledger.freeze ~loc:__LOC__ ledger in
          ( first
          , Mutable_ledger.freeze ~loc:__LOC__
              (Mutable_ledger.create ~parent:first) )
    in
    ( txns_with_witnesses
    , updated_stack1
    , updated_stack2
    , first_pass_ledger_end
    , carried_end
    , layers )

  (** Checks if the work has already been verified before by the snark pool logic *)
  let work_already_verified_check ~get_completed_work jobs work =
    let exception Statement_of_job_failure in
    let statement_of_job_exn job =
      Option.value_exn ~error:(Error.of_exn Statement_of_job_failure)
      @@ Scan_state.statement_of_job job
    in
    try
      let job_statements = One_or_two.map ~f:statement_of_job_exn jobs in
      let work_statement = Transaction_snark_work.statement work in
      let statements_match =
        Transaction_snark_work.Statement.equal job_statements work_statement
      in
      let matching_completed_work_in_pool = get_completed_work work_statement in
      match (statements_match, matching_completed_work_in_pool) with
      | true, Some (completed_work : Transaction_snark_work.Checked.t) ->
          let verified_proofs =
            Transaction_snark_work.Checked.proofs completed_work
            |> One_or_two.map ~f:Ledger_proof.Cached.read_proof_from_disk
          in
          let block_work_proofs =
            Transaction_snark_work.proofs work
            |> One_or_two.map ~f:Ledger_proof.Cached.read_proof_from_disk
          in
          if
            not
            @@ Fee.equal
                 (Transaction_snark_work.Checked.fee completed_work)
                 (Transaction_snark_work.fee work)
          then Second "fee_not_equal"
          else if
            not
            @@ Account.Key.equal
                 (Transaction_snark_work.Checked.prover completed_work)
                 (Transaction_snark_work.prover work)
          then Second "prover_account_not_equal"
          else if
            not
            @@ One_or_two.equal Ledger_proof.equal verified_proofs
                 block_work_proofs
          then Second "proof_not_equal"
          else First ()
      | _ ->
          Second "not_found_in_pool"
    with Statement_of_job_failure -> Second "statement_of_job_failure"

  let check_completed_works ~logger ~verifier ~get_completed_work scan_state
      (completed_works : Transaction_snark_work.t list) =
    let work_count = List.length completed_works in
    let job_pairs =
      Scan_state.k_work_pairs_for_new_diff scan_state ~k:work_count
    in
    let found_in_snarkpool_count = ref 0 in
    let mismatch_reasons = String.Table.create ~size:10 () in
    let jmps =
      List.concat_map (List.zip_exn job_pairs completed_works)
        ~f:(fun (jobs, work) ->
          match work_already_verified_check ~get_completed_work jobs work with
          | First () ->
              incr found_in_snarkpool_count ;
              []
          | Second reason ->
              String.Table.incr mismatch_reasons reason ;
              let message =
                Sok_message.create ~fee:work.fee ~prover:work.prover
              in
              One_or_two.(
                to_list
                  (map (zip_exn jobs work.proofs) ~f:(fun (job, proof) ->
                       ( job
                       , message
                       , Ledger_proof.Cached.read_proof_from_disk proof ) ) )) )
    in
    [%log debug]
      ~metadata:
        [ ("completed_work_found_in_pool", `Int !found_in_snarkpool_count)
        ; ( "non_skipped_reasons"
          , `Assoc
              (List.map (String.Table.to_alist mismatch_reasons)
                 ~f:(fun (reason, count) -> (reason, `Int count)) ) )
        ]
      "check_completed_works: completed works found in SNARK pool: \
       $completed_work_found_in_pool\n\
      \      Non skipped work reasons: $non_skipped_reasons" ;
    if List.is_empty jmps then Deferred.return (Ok ())
    else verify jmps ~logger ~verifier

  (**The total fee excess caused by any diff should be zero. In the case where
     the slots are split into two partitions, total fee excess of the transactions
     to be enqueued on each of the partitions should be zero respectively *)
  let check_zero_fee_excess scan_state data =
    let partitions = Scan_state.partition_if_overflowing scan_state in
    let txns_from_data data =
      List.fold_right ~init:(Ok []) data
        ~f:(fun (d : Scan_state.Transaction_with_witness.t) acc ->
          let%map.Or_error acc = acc in
          let t = d.transaction_with_status in
          t :: acc )
    in
    let total_fee_excess txns =
      List.fold_until txns ~init:Fee_excess.empty ~finish:Or_error.return
        ~f:(fun acc (txn : Transaction.t With_status.t) ->
          match
            let open Or_error.Let_syntax in
            let%bind fee_excess = Transaction.fee_excess txn.data in
            Fee_excess.combine acc fee_excess
          with
          | Ok fee_excess ->
              Continue fee_excess
          | Error _ as err ->
              Stop err )
      |> to_staged_ledger_or_error
    in
    let open Result.Let_syntax in
    let check data slots =
      let%bind txns = txns_from_data data |> to_staged_ledger_or_error in
      let%bind fee_excess = total_fee_excess txns in
      if Fee_excess.is_zero fee_excess then Ok ()
      else Error (Non_zero_fee_excess (slots, txns))
    in
    (*A block settles its own fees: the coinbase that ends it pays out whatever
      its transaction fees did not spend on provers. That is a property of the
      block, not of either side of a scan state boundary the block happens to
      span, so it is checked across the whole of the diff.*)
    check data partitions

  let update_coinbase_stack_and_get_data_impl ~logger ~constraint_constants
      ~global_slot ~first_partition_slots:slots ~no_second_partition
      ~signature_kind ~init_carried ledger pending_coinbase_collection
      transactions current_state_view state_and_body_hash =
    let open Deferred.Result.Let_syntax in
    let coinbase_exists txns =
      List.fold_until ~init:false txns
        ~f:(fun acc t ->
          match t.With_status.data with
          | Transaction.Coinbase _ ->
              Stop true
          | _ ->
              Continue acc )
        ~finish:Fn.id
    in
    if no_second_partition then (
      (*Single partition:
        1.Get the working stack [working_stack], the current one
        2.create data for enqueuing onto the scan state *)
      let%bind working_stack =
        working_stack pending_coinbase_collection |> Deferred.return
      in
      [%log internal] "Update_ledger_and_get_statements"
        ~metadata:[ ("partition", `String "single") ] ;
      let%map data, updated_stack, _, first_pass_ledger_end, carried_end, ledger
          =
        update_ledger_and_get_statements ~constraint_constants ~global_slot
          ~signature_kind ~init_carried ledger working_stack
          (transactions, None) current_state_view state_and_body_hash
      in
      [%log internal] "Update_ledger_and_get_statements_done" ;
      (*Filling the current tree allocates the next one*)
      let advance = List.length data >= slots in
      [%log internal] "Update_coinbase_stack_done"
        ~metadata:
          [ ("advance", `Bool advance)
          ; ("transactions_len", `Int (List.length transactions))
          ; ("data_len", `Int (List.length data))
          ] ;
      ( advance
      , data
      , Pending_coinbase.Update.Action.Update_one
      , `Update_one updated_stack
      , `First_pass_ledger_end first_pass_ledger_end
      , `Carried_end carried_end
      , ledger ) )
    else
      (*Two partition:
        Assumption: Only one of the partition will have coinbase transaction(s)in it.
        1. Get the latest stack for coinbase in the first set of transactions
        2. get the first set of scan_state data[data1]
        3. get a new stack for the second partition because the second set of
           transactions would start from the begining of the next tree in the
           scan_state
        4. The new stack is freshly allocated, so it starts empty
        5. get the second set of scan_state data[data2]*)
      let txns_for_partition1 = List.take transactions slots in
      let coinbase_in_first_partition = coinbase_exists txns_for_partition1 in
      let%bind working_stack1 =
        working_stack pending_coinbase_collection |> Deferred.return
      in
      let txns_for_partition2 = List.drop transactions slots in
      [%log internal] "Update_ledger_and_get_statements"
        ~metadata:[ ("partition", `String "both") ] ;
      let%bind ( data
               , updated_stack1
               , updated_stack2
               , first_pass_ledger_end
               , carried_end
               , ledger ) =
        update_ledger_and_get_statements ~constraint_constants ~global_slot
          ~signature_kind ~init_carried ledger working_stack1
          (txns_for_partition1, Some txns_for_partition2)
          current_state_view state_and_body_hash
      in
      [%log internal] "Update_ledger_and_get_statements_done" ;
      let second_has_data = List.length txns_for_partition2 > 0 in
      (*Filling the current tree allocates the next one*)
      let advance = List.length data >= slots in
      let%map pending_coinbase_action, stack_update =
        match (coinbase_in_first_partition, second_has_data) with
        | true, true ->
            (* The coinbase is a block's last transaction, so a diff that puts
               one in the first partition while the second still has
               transactions of its own is malformed. There is no longer an
               action that describes it. *)
            Deferred.Result.fail
              (Staged_ledger_error.Unexpected
                 (Error.of_string
                    "Coinbase in the first partition, but the second partition \
                     has transactions" ) )
        | true, false ->
            (* updated_stack1 has some new coinbase but parition 2 has no
               data and so we have only one stack to update *)
            Deferred.Result.return
              ( Pending_coinbase.Update.Action.Update_one
              , `Update_one updated_stack1 )
        | false, true ->
            (* updated_stack1 just has the new state. [updated stack2] might
               have coinbase, definitely has some data and therefore will have a
               non-dummy state. *)
            Deferred.Result.return
              ( Pending_coinbase.Update.Action.Update_two_coinbase_in_second
              , `Update_two (updated_stack1, updated_stack2) )
        | false, false ->
            (* a diff consists of only non-coinbase transactions. This is
               currently not possible because a diff will have a coinbase at the
               very least, so don't update anything? *)
            Deferred.Result.return
              (Pending_coinbase.Update.Action.Update_none, `Update_none)
      in
      [%log internal] "Update_coinbase_stack_done"
        ~metadata:
          [ ("advance", `Bool advance)
          ; ("coinbase_in_first_partition", `Bool coinbase_in_first_partition)
          ; ("second_has_data", `Bool second_has_data)
          ; ("txns_for_partition1_len", `Int (List.length txns_for_partition1))
          ; ("txns_for_partition2_len", `Int (List.length txns_for_partition2))
          ] ;
      ( advance
      , data
      , pending_coinbase_action
      , stack_update
      , `First_pass_ledger_end first_pass_ledger_end
      , `Carried_end carried_end
      , ledger )

  let update_coinbase_stack_and_get_data ~logger ~constraint_constants
      ~global_slot ~signature_kind ~snarked_up_to_height scan_state ledger
      pending_coinbase_collection transactions current_state_view
      state_and_body_hash =
    (*Nothing pending means the staged ledger is the snarked ledger, so the
      values the parent block already carries are the ones to continue from.
      There is no consensus field for the post-coinbase state, so it starts
      from the ledger the block is being applied to.*)
    let init_carried =
      scan_state_carried_registers scan_state
        ~default:
          { Carried_registers.blockchain_snarked_up_to_height =
              snarked_up_to_height
          ; total_currency =
              current_state_view
                .Zkapp_precondition.Protocol_state.Poly.total_currency
          ; ledger_after_coinbase =
              Frozen_ledger_hash.of_ledger_hash
                (Mutable_ledger.merkle_root ledger)
          ; total_supply_after_coinbase =
              current_state_view
                .Zkapp_precondition.Protocol_state.Poly.total_currency
          }
    in
    let { Scan_state.Space_partition.first = slots, _; second } =
      Scan_state.partition_if_overflowing scan_state
    in
    if not @@ List.is_empty transactions then
      update_coinbase_stack_and_get_data_impl ~logger ~constraint_constants
        ~global_slot ~first_partition_slots:slots
        ~no_second_partition:(Option.is_none second) ~signature_kind
        ~init_carried ledger pending_coinbase_collection transactions
        current_state_view state_and_body_hash
    else (
      [%log internal] "Update_coinbase_stack_done" ;
      let first_pass_ledger_end = Mutable_ledger.merkle_root ledger in
      let first = Mutable_ledger.freeze ~loc:__LOC__ ledger in
      let rest =
        Mutable_ledger.freeze ~loc:__LOC__ (Mutable_ledger.create ~parent:first)
      in
      Deferred.return
        (Ok
           ( false
           , []
           , Pending_coinbase.Update.Action.Update_none
           , `Update_none
           , `First_pass_ledger_end first_pass_ledger_end
           , `Carried_end init_carried
           , (first, rest) ) ) )

  (* Update the pending_coinbase tree with the updated current stack, delete the
     oldest stack if a proof was emitted, and allocate the next stack if the
     current scan state tree was filled *)
  let update_pending_coinbase_collection ~ring_size pending_coinbase_collection
      stack_update ~advance ~ledger_proof =
    let open Result.Let_syntax in
    (* Deleting oldest stack if proof emitted *)
    let%bind pending_coinbase_collection_updated1 =
      match ledger_proof with
      | Some proof ->
          let%bind oldest_stack, pending_coinbase_collection_updated1 =
            Pending_coinbase.remove_coinbase_stack ~ring_size
              pending_coinbase_collection
            |> to_staged_ledger_or_error
          in
          let ledger_proof_stack =
            (Ledger_proof.Cached.statement proof).target.pending_coinbase_stack
          in
          let%map () =
            if Pending_coinbase.Stack.equal oldest_stack ledger_proof_stack then
              Ok ()
            else
              Error
                (Staged_ledger_error.Unexpected
                   (Error.of_string
                      "Pending coinbase stack of the ledger proof did not \
                       match the oldest stack in the pending coinbase tree." )
                )
          in
          pending_coinbase_collection_updated1
      | None ->
          Ok pending_coinbase_collection
    in
    (* Updating the current stack *)
    let%bind pending_coinbase_collection_updated2 =
      match stack_update with
      | `Update_none ->
          Ok pending_coinbase_collection_updated1
      | `Update_one stack1 | `Update_two (stack1, _) ->
          Pending_coinbase.update_current_stack
            pending_coinbase_collection_updated1 stack1
          |> to_staged_ledger_or_error
    in
    (* Allocating the next stack, and filling it with the transactions that
       went into the new tree *)
    let%bind pending_coinbase_collection_updated3 =
      if advance then
        Pending_coinbase.advance ~ring_size pending_coinbase_collection_updated2
        |> to_staged_ledger_or_error
      else Ok pending_coinbase_collection_updated2
    in
    match stack_update with
    | `Update_two (_, stack2) ->
        Pending_coinbase.update_current_stack
          pending_coinbase_collection_updated3 stack2
        |> to_staged_ledger_or_error
    | `Update_none | `Update_one _ ->
        Ok pending_coinbase_collection_updated3

  let coinbase_for_blockchain_snark = function
    | None ->
        Currency.Amount.zero
    | Some amount ->
        amount

  let apply_diff ?(skip_verification = false) ~logger ~constraint_constants
      ~global_slot ~current_state_view ~state_and_body_hash ~log_prefix
      ~zkapp_cmd_limit_hardcap ~signature_kind ~snarked_up_to_height t
      pre_diff_info =
    let open Deferred.Result.Let_syntax in
    let max_throughput =
      Int.pow 2 t.constraint_constants.transaction_capacity_log_2
    in
    let spots_available, proofs_waiting =
      let jobs = Scan_state.all_work_statements_exn t.scan_state in
      ( Int.min (Scan_state.free_space t.scan_state) max_throughput
      , List.length jobs )
    in
    let new_ledger =
      Mutable_ledger.create ~parent:(Immutable_ledger.unsafe_of_ledger t.ledger)
    in
    let transactions, works, commands_count, coinbase = pre_diff_info in
    let accounts_accessed =
      List.fold_left ~init:Account_id.Set.empty transactions ~f:(fun set txn ->
          Account_id.Set.(
            union set
              (of_list (Transaction.accounts_referenced txn.With_status.data))) )
      |> Set.to_list
    in
    Mutable_ledger.unsafe_preload_accounts_from_parent new_ledger
      accounts_accessed ;
    let%bind () =
      (* Check number of zkApps in a block does not exceed hardcap *)
      O1trace.thread "zkapp_hardcap_check" (fun () ->
          let is_zkapp : Transaction.t With_status.t -> bool = function
            | { With_status.data =
                  Transaction.Command (Mina_base.User_command.Zkapp_command _)
              ; status = _
              } ->
                true
            | _ ->
                false
          in
          let zk_app_count = List.count ~f:is_zkapp transactions in
          if zk_app_count > zkapp_cmd_limit_hardcap then
            Deferred.Result.fail
              (Staged_ledger_error.ZkApps_exceed_limit
                 (zk_app_count, zkapp_cmd_limit_hardcap) )
          else Deferred.Result.return () )
    in
    [%log internal] "Update_coinbase_stack"
      ~metadata:
        [ ("transactions", `Int (List.length transactions))
        ; ("works", `Int (List.length works))
        ; ("commands_count", `Int commands_count)
        ; ("coinbases", `Int (if Option.is_some coinbase then 1 else 0))
        ; ("spots_available", `Int spots_available)
        ; ("proofs_waiting", `Int proofs_waiting)
        ; ("max_throughput", `Int max_throughput)
        ] ;
    let%bind ( advance
             , data
             , stack_update_in_snark
             , stack_update
             , `First_pass_ledger_end first_pass_ledger_end
             , `Carried_end carried_end
             , (first_layer, new_ledger) ) =
      O1trace.thread "update_coinbase_stack_start_time" (fun () ->
          update_coinbase_stack_and_get_data ~logger ~constraint_constants
            ~global_slot ~signature_kind ~snarked_up_to_height t.scan_state
            new_ledger t.pending_coinbase_collection transactions
            current_state_view state_and_body_hash )
    in
    let witnesses = List.map data ~f:fst in
    let accounts_created = List.concat_map data ~f:snd in
    let slots = List.length data in
    let work_count = List.length works in
    let required_pairs = Scan_state.work_statements_for_new_diff t.scan_state in
    [%log internal] "Check_for_sufficient_snark_work"
      ~metadata:
        [ ("required_pairs", `Int (List.length required_pairs))
        ; ("work_count", `Int work_count)
        ; ("slots", `Int slots)
        ; ("free_space", `Int (Scan_state.free_space t.scan_state))
        ] ;
    let%bind () =
      O1trace.thread "check_for_sufficient_snark_work" (fun () ->
          let required = List.length required_pairs in
          if
            work_count < required
            && List.length data
               > Scan_state.free_space t.scan_state - required + work_count
          then
            Deferred.Result.fail
              (Staged_ledger_error.Insufficient_work
                 (sprintf
                    !"Insufficient number of transaction snark work (slots \
                      occupying: %d)  required %d, got %d"
                    slots required work_count ) )
          else Deferred.Result.return () )
    in
    [%log internal] "Check_zero_fee_excess" ;
    let%bind () =
      Deferred.return (check_zero_fee_excess t.scan_state witnesses)
    in
    [%log internal] "Fill_work_and_enqueue_transactions" ;
    let%bind res_opt, scan_state' =
      O1trace.thread "fill_work_and_enqueue_transactions" (fun () ->
          let r =
            Scan_state.fill_work_and_enqueue_transactions t.scan_state ~logger
              witnesses works
          in
          Or_error.iter_error r ~f:(fun e ->
              let data_json =
                `List
                  (List.map witnesses
                     ~f:(fun
                          { Scan_state.Transaction_with_witness.statement; _ }
                        -> Transaction_snark.Statement.to_yojson statement ) )
              in
              [%log error]
                ~metadata:
                  [ ( "scan_state"
                    , `String (Scan_state.snark_job_list_json t.scan_state) )
                  ; ("data", data_json)
                  ; ("error", Error_json.error_to_yojson e)
                  ; ("prefix", `String log_prefix)
                  ]
                !"$prefix: Unexpected error when applying diff data $data to \
                  the scan_state $scan_state: $error" ) ;
          Deferred.return (to_staged_ledger_or_error r) )
    in
    let snarked_ledgers_below =
      if
        Scan_state.completes_tree scan_state'
          ~parent_state_hash:(fst state_and_body_hash)
      then [ first_layer ]
      else (
        Immutable_ledger.commit_into_parent ~loc:__LOC__ new_ledger
          ~parent:first_layer ;
        [] )
    in
    let%bind () = yield_result () in
    [%log internal] "Update_pending_coinbase_collection" ;
    let%bind updated_pending_coinbase_collection' =
      O1trace.thread "update_pending_coinbase_collection" (fun () ->
          update_pending_coinbase_collection
            ~ring_size:
              (Genesis_constants.Constraint_constants.pending_coinbase_ring_size
                 t.constraint_constants )
            t.pending_coinbase_collection stack_update ~advance
            ~ledger_proof:res_opt
          |> Deferred.return )
    in
    let%bind () = yield_result () in
    let coinbase_amount = coinbase_for_blockchain_snark coinbase in
    let%bind latest_pending_coinbase_stack =
      newest_pending_coinbase_stack ~constraint_constants:t.constraint_constants
        ~scan_state:scan_state' updated_pending_coinbase_collection'
      |> to_staged_ledger_or_error |> Deferred.return
    in
    let%bind () = yield_result () in
    let%map () =
      if skip_verification || List.is_empty data then Deferred.return (Ok ())
      else (
        [%log internal] "Verify_scan_state_after_apply" ;
        O1trace.thread "verify_scan_state_after_apply" (fun () ->
            Deferred.(
              verify_scan_state_after_apply ~constraint_constants ~logger
                ~carried_end ~first_pass_ledger_end
                ~second_pass_ledger_end:
                  (Frozen_ledger_hash.of_ledger_hash
                     (Immutable_ledger.merkle_root new_ledger) )
                ~pending_coinbase_stack:latest_pending_coinbase_stack
                scan_state'
              >>| to_staged_ledger_or_error) ) )
    in
    [%log debug]
      ~metadata:
        [ ("user_command_count", `Int commands_count)
        ; ("coinbase_count", `Int (if Option.is_some coinbase then 1 else 0))
        ; ("spots_available", `Int spots_available)
        ; ("proof_bundles_waiting", `Int proofs_waiting)
        ; ("work_count", `Int (List.length works))
        ; ("prefix", `String log_prefix)
        ]
      "$prefix: apply_diff block info: No of transactions \
       included:$user_command_count\n\
      \      Coinbase parts:$coinbase_count Spots\n\
      \      available:$spots_available Pending work in the \
       scan-state:$proof_bundles_waiting Work included:$work_count" ;
    let new_staged_ledger =
      { scan_state = scan_state'
      ; ledger = Immutable_ledger.unsafe_to_ledger new_ledger
      ; constraint_constants = t.constraint_constants
      ; pending_coinbase_collection = updated_pending_coinbase_collection'
      ; snarked_ledgers_below
      }
    in
    ( `Ledger_proof res_opt
    , `Staged_ledger new_staged_ledger
    , `Accounts_created accounts_created
    , `Pending_coinbase_update
        ( advance
        , { Pending_coinbase.Update.Poly.action = stack_update_in_snark
          ; coinbase_amount
          } )
      (*The supply the block leaves in circulation, taken from the register the
        coinbase set rather than recomputed: the block's protocol state has to
        claim the same value the coinbase recorded.*)
    , `Staged_total_supply
        carried_end.Carried_registers.total_supply_after_coinbase )

  let update_metrics (t : t) (witness : Staged_ledger_diff.t) =
    let open Or_error.Let_syntax in
    let commands = Staged_ledger_diff.commands witness in
    let work = Staged_ledger_diff.completed_works witness in
    let%bind total_txn_fee =
      sum_fees commands ~f:(fun { data = cmd; _ } -> User_command.fee cmd)
    in
    let%bind total_snark_fee = sum_fees work ~f:Transaction_snark_work.fee in
    let%bind () = Scan_state.update_metrics t.scan_state in
    Or_error.try_with (fun () ->
        let open Mina_metrics in
        Gauge.set Scan_state_metrics.snark_fee_per_block
          (Int.to_float @@ Fee.to_nanomina_int total_snark_fee) ;
        Gauge.set Scan_state_metrics.transaction_fees_per_block
          (Int.to_float @@ Fee.to_nanomina_int total_txn_fee) ;
        Gauge.set Scan_state_metrics.purchased_snark_work_per_block
          (Float.of_int @@ List.length work) ;
        Gauge.set Scan_state_metrics.snark_work_required
          (Float.of_int
             (List.length (Scan_state.all_work_statements_exn t.scan_state)) ) )

  let forget_prediff_info ((a : Transaction.Valid.t With_status.t list), b, c, d)
      =
    (List.map ~f:(With_status.map ~f:Transaction.forget) a, b, c, d)

  type transaction_pool_proxy = Check_commands.transaction_pool_proxy

  let apply ?skip_verification ~constraint_constants ~global_slot
      ~get_completed_work ~logger ~verifier ~current_state_view
      ~state_and_body_hash ~coinbase_receiver ~supercharge_coinbase
      ~zkapp_cmd_limit_hardcap ~signature_kind ~snarked_up_to_height
      ?(transaction_pool_proxy = Check_commands.dummy_transaction_pool_proxy) t
      (witness : Staged_ledger_diff.t) =
    let open Deferred.Result.Let_syntax in
    let work = Staged_ledger_diff.completed_works witness in
    let%bind () =
      O1trace.thread "check_completed_works" (fun () ->
          match skip_verification with
          | Some `All | Some `Proofs ->
              return ()
          | None ->
              [%log internal] "Check_completed_works"
                ~metadata:[ ("work_count", `Int (List.length work)) ] ;
              check_completed_works ~get_completed_work ~logger ~verifier
                t.scan_state work )
    in
    [%log internal] "Prediff" ;
    let check =
      match skip_verification with
      | Some `All ->
          (* These blocks were already fully verified before persistence;
             skip signature/proof verification when loading from disk. *)
          fun cs ->
           Deferred.Or_error.return
             (Ok
                (List.map cs ~f:(fun { With_status.data; _ } ->
                     let (`If_this_is_used_it_should_have_a_comment_justifying_it
                           v ) =
                       User_command.to_valid_unsafe data
                     in
                     v ) ) )
      | _ ->
          Check_commands.check_commands t.ledger ~verifier
            ~transaction_pool_proxy
    in
    let%bind prediff =
      Pre_diff_info.get witness ~constraint_constants ~coinbase_receiver
        ~supercharge_coinbase ~check
      |> Deferred.map
           ~f:
             (Result.map_error ~f:(fun error ->
                  Staged_ledger_error.Pre_diff error ) )
    in
    let apply_diff_start_time = Core.Time.now () in
    [%log internal] "Apply_diff" ;
    let%map ((_, `Staged_ledger new_staged_ledger, _, _, _) as res) =
      apply_diff
        ~skip_verification:
          ([%equal: [ `All | `Proofs ] option] skip_verification (Some `All))
        ~constraint_constants ~global_slot t
        (forget_prediff_info prediff)
        ~logger ~current_state_view ~state_and_body_hash
        ~log_prefix:"apply_diff" ~zkapp_cmd_limit_hardcap ~signature_kind
        ~snarked_up_to_height
    in
    [%log internal] "Diff_applied" ;
    [%log debug]
      ~metadata:
        [ ( "time_elapsed"
          , `Float Core.Time.(Span.to_ms @@ diff (now ()) apply_diff_start_time)
          )
        ]
      "Staged_ledger.apply_diff take $time_elapsed" ;
    let () =
      Or_error.iter_error (update_metrics new_staged_ledger witness)
        ~f:(fun e ->
          [%log error]
            ~metadata:[ ("error", Error_json.error_to_yojson e) ]
            !"Error updating metrics after applying staged_ledger diff: $error" )
    in
    res

  let apply_diff_unchecked ~constraint_constants ~global_slot ~logger
      ~current_state_view ~state_and_body_hash ~coinbase_receiver
      ~supercharge_coinbase ~zkapp_cmd_limit_hardcap ~signature_kind
      ~snarked_up_to_height t
      (sl_diff : Staged_ledger_diff.With_valid_signatures_and_proofs.t) =
    let open Deferred.Result.Let_syntax in
    let%bind prediff =
      Result.map_error ~f:(fun error -> Staged_ledger_error.Pre_diff error)
      @@ Pre_diff_info.get_unchecked ~constraint_constants ~coinbase_receiver
           ~supercharge_coinbase sl_diff
      |> Deferred.return
    in
    apply_diff t
      (forget_prediff_info prediff)
      ~constraint_constants ~global_slot ~logger ~current_state_view
      ~state_and_body_hash ~log_prefix:"apply_diff_unchecked"
      ~zkapp_cmd_limit_hardcap ~signature_kind ~snarked_up_to_height

  module Resources = struct
    type t =
      { max_space : int (*max space available currently*)
      ; partitions : Scan_state.Space_partition.t
            (*The slots that make up max_space, with the amount of work that can
              be purchased for each partition*)
      ; commands_rev : User_command.Valid.t list
      ; commands_count : int (*[List.length commands_rev]*)
      ; commands_fee_sum : Fee.t Or_error.t
            (*[command_fees commands_rev], maintained incrementally*)
      ; completed_work_rev : Transaction_snark_work.Checked.t list
      ; completed_work_count : int (*[List.length completed_work_rev]*)
      ; fee_transfers : Fee.t Public_key.Compressed.Map.t
      ; other_prover_count : int
            (*number of [fee_transfers] keys other than [receiver_pk]*)
      ; other_prover_fees : Fee.t Or_error.t
            (*fees in [fee_transfers] owed to provers other than [receiver_pk]*)
      ; coinbase : Coinbase.Fee_transfer.t Staged_ledger_diff.At_most_one.t
      ; supercharge_coinbase : bool
      ; receiver_pk : Public_key.Compressed.t
      ; budget : Fee.t Or_error.t
      ; is_coinbase_receiver_new : bool
      }

    let coinbase_ft (cw : Transaction_snark_work.Checked.t) =
      let fee = Transaction_snark_work.Checked.fee cw in
      let receiver_pk = Transaction_snark_work.Checked.prover cw in
      (* Here we could not add the fee transfer if the prover=receiver_pk but
         retaining it to preserve that information in the
         staged_ledger_diff. It will be checked in apply_diff before adding*)
      Option.some_if
        Fee.(fee > Fee.zero)
        (Coinbase.Fee_transfer.create ~receiver_pk ~fee)

    let cheapest_two_work (works : Transaction_snark_work.Checked.t list) =
      let open Transaction_snark_work.Checked in
      List.fold works ~init:(None, None) ~f:(fun (w1, w2) w ->
          match (w1, w2) with
          | None, _ ->
              (Some w, None)
          | Some x, None ->
              if Fee.compare (fee w) (fee x) < 0 then (Some w, w1)
              else (w1, Some w)
          | Some x, Some y ->
              if Fee.compare (fee w) (fee x) < 0 then (Some w, w1)
              else if Fee.compare (fee w) (fee y) < 0 then (w1, Some w)
              else (w1, w2) )

    let coinbase_work
        ~(constraint_constants : Genesis_constants.Constraint_constants.t)
        (works : Transaction_snark_work.Checked.t list)
        ~is_coinbase_receiver_new ~supercharge_coinbase =
      let open Option.Let_syntax in
      let min1, _min2 = cheapest_two_work works in
      let diff ws ws' =
        List.filter ws ~f:(fun w ->
            List.mem ws'
              (Transaction_snark_work.Checked.statement w)
              ~equal:Transaction_snark_work.Statement.equal
            |> not )
      in
      let%bind coinbase_amount =
        coinbase_amount ~supercharge_coinbase ~constraint_constants
      in
      let%bind budget =
        (* if the coinbase receiver is new then the account creation fee will be
           deducted from the reward *)
        if is_coinbase_receiver_new then
          Currency.Amount.(
            sub coinbase_amount
              (of_fee constraint_constants.account_creation_fee))
        else Some coinbase_amount
      in
      let stmt = Transaction_snark_work.Checked.statement in
      Option.map min1 ~f:(fun w ->
          if Amount.(of_fee (Transaction_snark_work.Checked.fee w) <= budget)
          then
            let cb = Staged_ledger_diff.At_most_one.One (coinbase_ft w) in
            (cb, diff works [ stmt w ])
          else
            let cb = Staged_ledger_diff.At_most_one.One None in
            (cb, works) )

    let cw_unchecked work = List.map work ~f:Transaction_snark_work.forget

    (* The fee transfers owed to the provers of [rem_cw], as an association
       list. Provers may occur more than once. *)
    let singles_of_remaining_work rem_cw =
      List.filter_map (cw_unchecked rem_cw)
        ~f:(fun { Transaction_snark_work.fee; prover; _ } ->
          if Fee.equal fee Fee.zero then None else Some (prover, fee) )
      |> List.rev

    let init_coinbase_and_fee_transfers ~constraint_constants cw_list ~job_count
        ~slots ~is_coinbase_receiver_new ~supercharge_coinbase =
      let coinbase, rem_cw =
        match
          coinbase_work ~constraint_constants cw_list ~is_coinbase_receiver_new
            ~supercharge_coinbase
        with
        | Some (ft, rem_cw) ->
            (ft, rem_cw)
        | None ->
            (* Coinbase could not be added because work-fees > coinbase-amount *)
            if job_count = 0 || slots - job_count >= 1 then
              (* Either no jobs are required or there is a free slot that can be
                 filled without having to include any work *)
              (One None, cw_list)
            else (Zero, cw_list)
      in
      (coinbase, singles_of_remaining_work rem_cw)

    let command_fees commands =
      sum_fees commands ~f:(fun t -> User_command.(fee (forget_check t)))

    let count_other_provers ~receiver_pk fee_transfers =
      Public_key.Compressed.Map.counti fee_transfers ~f:(fun ~key ~data:_ ->
          not (Public_key.Compressed.equal receiver_pk key) )

    let sum_other_prover_fees ~receiver_pk fee_transfers =
      let open Or_error.Let_syntax in
      Public_key.Compressed.Map.fold fee_transfers ~init:(Ok Fee.zero)
        ~f:(fun ~key ~data fees ->
          let%bind others = fees in
          if Public_key.Compressed.equal receiver_pk key then Ok others
          else option "Fee overflow" (Fee.add others data) )

    (* Install a new [fee_transfers] map, refreshing the quantities derived
       from it. *)
    let set_fee_transfers t fee_transfers =
      { t with
        fee_transfers
      ; other_prover_count =
          count_other_provers ~receiver_pk:t.receiver_pk fee_transfers
      ; other_prover_fees =
          sum_other_prover_fees ~receiver_pk:t.receiver_pk fee_transfers
      }

    let init ~constraint_constants (uc_seq : User_command.Valid.t Sequence.t)
        (cw_seq : Transaction_snark_work.Checked.t Sequence.t)
        (partitions : Scan_state.Space_partition.t) ~receiver_pk
        ~supercharge_coinbase ~is_coinbase_receiver_new =
      let slots, job_count = partitions.first in
      let uc_list = Sequence.to_list uc_seq in
      let cw_list = Sequence.to_list cw_seq in
      let coinbase, singles =
        init_coinbase_and_fee_transfers ~constraint_constants cw_list ~job_count
          ~slots ~is_coinbase_receiver_new ~supercharge_coinbase
      in
      let fee_transfers =
        Public_key.Compressed.Map.of_alist_reduce singles ~f:(fun f1 f2 ->
            Option.value_exn (Fee.add f1 f2) )
      in
      let commands_fee_sum = command_fees uc_list in
      let budget =
        Or_error.map2 commands_fee_sum
          (sum_fees
             (List.filter
                ~f:(fun (k, _) ->
                  not (Public_key.Compressed.equal k receiver_pk) )
                singles )
             ~f:snd )
          ~f:(fun r c -> option "budget did not suffice" (Fee.sub r c))
        |> Or_error.join
      in
      { max_space = slots + Option.value_map partitions.second ~default:0 ~f:fst
      ; partitions
      ; commands_rev =
          uc_list
          (* Completed work in reverse order for faster removal of proofs if
             budget doesn't suffice *)
      ; commands_count = List.length uc_list
      ; commands_fee_sum
      ; completed_work_rev = List.rev cw_list
      ; completed_work_count = List.length cw_list
      ; fee_transfers
      ; other_prover_count = count_other_provers ~receiver_pk fee_transfers
      ; other_prover_fees = sum_other_prover_fees ~receiver_pk fee_transfers
      ; supercharge_coinbase
      ; receiver_pk
      ; coinbase
      ; budget
      ; is_coinbase_receiver_new
      }

    let reselect_coinbase_work ~constraint_constants t =
      let coinbase, rem_cw =
        match t.coinbase with
        | Staged_ledger_diff.At_most_one.Zero ->
            (t.coinbase, t.completed_work_rev)
        | One _ -> (
            match
              coinbase_work ~constraint_constants t.completed_work_rev
                ~is_coinbase_receiver_new:t.is_coinbase_receiver_new
                ~supercharge_coinbase:t.supercharge_coinbase
            with
            | None ->
                (One None, t.completed_work_rev)
            | Some (ft, rem_cw) ->
                (ft, rem_cw) )
      in
      let singles = singles_of_remaining_work rem_cw in
      let fee_transfers =
        Public_key.Compressed.Map.of_alist_reduce singles ~f:(fun f1 f2 ->
            Option.value_exn (Fee.add f1 f2) )
      in
      set_fee_transfers { t with coinbase } fee_transfers

    let rebudget t =
      let revenue = t.commands_fee_sum in
      let cost = t.other_prover_fees in
      Or_error.map2 revenue cost ~f:(fun r c ->
          option "budget did not suffice" (Fee.sub r c) )
      |> Or_error.join

    let budget_sufficient t =
      match t.budget with Ok _ -> true | Error _ -> false

    let coinbase_added t =
      match t.coinbase with
      | Staged_ledger_diff.At_most_one.Zero ->
          0
      | One _ ->
          1

    let slots_occupied t =
      (* The receiver's own share of the transaction fees is paid by the
         coinbase, so it costs no slot of its own. *)
      let total_fee_transfer_pks = t.other_prover_count in
      t.commands_count + ((total_fee_transfer_pks + 1) / 2) + coinbase_added t

    let work_done ~slots ~work (max_space, max_jobs) =
      (* If more jobs were added in the previous diff then (
         max_space-max_jobs) slots can go for free in this diff *)
      work >= max_jobs || slots <= max_space - max_jobs

    let space_constraint_satisfied t =
      let occupied = slots_occupied t in
      occupied <= t.max_space

    let work_constraint_satisfied (t : t) =
      let satisfied ~slots ~work partition =
        (* Are we doing all the work available? *)
        let all_proofs = work_done ~slots ~work partition in
        (* enough work *)
        let enough_work = work >= slots in
        (* if there are no transactions then don't need any proofs *)
        all_proofs || slots = 0 || enough_work
      in
      let slots = slots_occupied t in
      let work = t.completed_work_count in
      let ((first_slots, first_jobs) as first) = t.partitions.first in
      match t.partitions.second with
      | Some second when slots > first_slots ->
          (* The next tree can only be started once all of the work for the
             current one is done *)
          work >= first_jobs
          && satisfied ~slots:(slots - first_slots) ~work:(work - first_jobs)
               second
      | _ ->
          satisfied ~slots ~work first

    (* Work for the second partition can't be included unless there are
       transactions in it *)
    let has_work_for_unused_partition t =
      let first_slots, first_jobs = t.partitions.first in
      slots_occupied t <= first_slots && t.completed_work_count > first_jobs

    let discard_last_work ~constraint_constants t =
      match t.completed_work_rev with
      | [] ->
          (t, None)
      | w :: rem_work ->
          let new_t =
            reselect_coinbase_work ~constraint_constants
              { t with
                completed_work_rev = rem_work
              ; completed_work_count = t.completed_work_count - 1
              }
          in
          ({ new_t with budget = rebudget new_t }, Some w)

    let discard_user_command t =
      let decr_coinbase t =
        (* When discarding coinbase's fee transfer, add the fee transfer to the
           fee_transfers map so that budget checks can be done *)
        let update_fee_transfers t (ft : Coinbase.Fee_transfer.t) coinbase =
          let updated_fee_transfers =
            Public_key.Compressed.Map.update t.fee_transfers ft.receiver_pk
              ~f:(fun _ -> ft.fee)
          in
          let new_t =
            set_fee_transfers { t with coinbase } updated_fee_transfers
          in
          let updated_budget = rebudget new_t in
          { new_t with budget = updated_budget }
        in
        match t.coinbase with
        | Staged_ledger_diff.At_most_one.Zero ->
            t
        | One None ->
            { t with coinbase = Staged_ledger_diff.At_most_one.Zero }
        | One (Some ft) ->
            update_fee_transfers t ft Zero
      in
      match t.commands_rev with
      | [] ->
          (* If we have reached here then it means we couldn't afford a slot for
             coinbase as well *)
          (decr_coinbase t, None)
      | uc :: rem_commands ->
          let uc_fee = User_command.(fee (forget_check uc)) in
          let commands_fee_sum =
            (* [sum_fees] folds from zero, so when the sum over [commands_rev]
               did not overflow neither does the sum over any suffix of it, and
               the suffix sum is exactly the total less the removed fee. The
               fallbacks recompute so that the overflow cases stay exact. *)
            match t.commands_fee_sum with
            | Ok total -> (
                match Fee.sub total uc_fee with
                | Some rest ->
                    Ok rest
                | None ->
                    command_fees rem_commands )
            | Error _ ->
                command_fees rem_commands
          in
          let new_t =
            { t with
              commands_rev = rem_commands
            ; commands_count = t.commands_count - 1
            ; commands_fee_sum
            }
          in
          let budget =
            match t.budget with
            | Ok b ->
                option "Fee insufficient" (Fee.sub b uc_fee)
            | _ ->
                rebudget new_t
          in
          ({ new_t with budget }, Some uc)

    (* Is the work constraint satisfied after discarding a work bundle? Applied
       to the result of [discard_last_work], having reached it with more than
       enough work. *)
    let more_work t =
      let slots = slots_occupied t in
      let cw_count = t.completed_work_count in
      cw_count > 0 && cw_count >= slots
  end

  let rec check_constraints_and_update ~constraint_constants
      (resources : Resources.t) log =
    if Resources.has_work_for_unused_partition resources then
      let resources', work_opt =
        Resources.discard_last_work ~constraint_constants resources
      in
      check_constraints_and_update ~constraint_constants resources'
        (Option.value_map work_opt ~default:log ~f:(fun work ->
             Diff_creation_log.discard_completed_work `Extra_work work log ) )
    else if Resources.slots_occupied resources = 0 then (resources, log)
    else if Resources.work_constraint_satisfied resources then
      if
        (* There's enough work. Check if they satisfy other constraints *)
        Resources.budget_sufficient resources
      then
        if Resources.space_constraint_satisfied resources then (resources, log)
        else
          let without_last_work =
            Resources.discard_last_work ~constraint_constants resources
          in
          if Resources.more_work (fst without_last_work) then
            (* There are too many fee_transfers(from the proofs) occupying the slots. discard one and check *)
            let resources', work_opt = without_last_work in
            check_constraints_and_update ~constraint_constants resources'
              (Option.value_map work_opt ~default:log ~f:(fun work ->
                   Diff_creation_log.discard_completed_work `Extra_work work log )
              )
          else
            (* Well, there's no space; discard a user command *)
            let resources', uc_opt = Resources.discard_user_command resources in
            check_constraints_and_update ~constraint_constants resources'
              (Option.value_map uc_opt ~default:log ~f:(fun uc ->
                   Diff_creation_log.discard_command `No_space
                     (User_command.forget_check uc)
                     log ) )
      else
        (* insufficient budget; reduce the cost*)
        let resources', work_opt =
          Resources.discard_last_work ~constraint_constants resources
        in
        check_constraints_and_update ~constraint_constants resources'
          (Option.value_map work_opt ~default:log ~f:(fun work ->
               Diff_creation_log.discard_completed_work `Insufficient_fees work
                 log ) )
    else
      (* There isn't enough work for the transactions. Discard a transaction and
         check again *)
      let resources', uc_opt = Resources.discard_user_command resources in
      check_constraints_and_update ~constraint_constants resources'
        (Option.value_map uc_opt ~default:log ~f:(fun uc ->
             Diff_creation_log.discard_command `No_work
               (User_command.forget_check uc)
               log ) )

  let one_prediff ~constraint_constants cw_seq ts_seq ~receiver
      (partitions : Scan_state.Space_partition.t) ~is_coinbase_receiver_new
      ~supercharge_coinbase =
    O1trace.sync_thread "create_staged_ledger_diff_one_prediff" (fun () ->
        let init_resources =
          Resources.init ~constraint_constants ts_seq cw_seq partitions
            ~receiver_pk:receiver ~is_coinbase_receiver_new
            ~supercharge_coinbase
        in
        let log =
          Diff_creation_log.init
            ~completed_work:(Sequence.of_list init_resources.completed_work_rev)
            ~commands:(Sequence.of_list init_resources.commands_rev)
            ~coinbase:init_resources.coinbase
            ~available_slots:init_resources.max_space
            ~required_work_count:
              ( snd partitions.first
              + Option.value_map partitions.second ~default:0 ~f:snd )
        in
        check_constraints_and_update ~constraint_constants init_resources log )

  (* A block's transactions are its commands, then its fee transfers, then its
     coinbase. Which of them fall in the next scan state tree depends only on
     how many there are, so the diff needs just one pre-diff even when it spans
     two trees. *)
  let generate ~constraint_constants cw_seq ts_seq ~receiver
      ~is_coinbase_receiver_new ~supercharge_coinbase
      (partitions : Scan_state.Space_partition.t) =
    let (res : Resources.t), log =
      one_prediff ~constraint_constants cw_seq ts_seq ~receiver partitions
        ~is_coinbase_receiver_new ~supercharge_coinbase
    in
    let log =
      Diff_creation_log.end_log log
        ~completed_work:(Sequence.of_list res.completed_work_rev)
        ~commands:(Sequence.of_list res.commands_rev)
        ~coinbase:res.coinbase
    in
    (* We have to reverse here because we only know they work in THIS order *)
    let pre_diff =
      { Staged_ledger_diff.Pre_diff_two.commands = List.rev res.commands_rev
      ; completed_works = List.rev res.completed_work_rev
      ; coinbase =
          ( match res.coinbase with
          | Zero ->
              Staged_ledger_diff.At_most_two.Zero
          | One x ->
              One x )
      ; internal_command_statuses =
          [] (*updated later based on application result*)
      }
    in
    ((pre_diff, None), [ log ])

  let can_apply_supercharged_coinbase_exn ~winner ~epoch_ledger ~global_slot =
    Sparse_ledger.has_locked_tokens_exn ~global_slot
      ~account_id:(Account_id.create winner Token_id.default)
      epoch_ledger
    |> not

  (* Build the diff against a non-hashing ledger over [base_ledger]. It holds
     its writes in a mask of its own and never commits them, so [base_ledger]
     is left as it was, and it maintains no merkle hashes, which is the bulk
     of what applying a transaction to it would otherwise cost. *)
  let with_non_hashing_ledger base_ledger ~f =
    f (Ledger.Non_hashing_ledger.of_ledger base_ledger)

  let create_diff
      ~(constraint_constants : Genesis_constants.Constraint_constants.t)
      ~(global_slot : Mina_numbers.Global_slot_since_genesis.t)
      ?(log_block_creation = false) t ~coinbase_receiver ~logger
      ~current_state_view ~zkapp_cmd_limit
      ~(transactions_by_fee : User_command.Valid.t Sequence.t)
      ~(get_completed_work :
            Transaction_snark_work.Statement.t
         -> Transaction_snark_work.Checked.t option ) ~supercharge_coinbase =
    O1trace.sync_thread "create_staged_ledger_diff" (fun () ->
        let open Result.Let_syntax in
        let module Transaction_validator =
          Transaction_snark.Transaction_validator
        in
        with_non_hashing_ledger t.ledger ~f:(fun packing_ledger ->
            let is_new_account pk =
              Ledger.Non_hashing_ledger.location_of_account packing_ledger
                (Account_id.create pk Token_id.default)
              |> Option.is_none
            in
            let is_coinbase_receiver_new = is_new_account coinbase_receiver in
            if supercharge_coinbase then
              [%log info]
                "No locked tokens in the delegator/delegatee account, applying \
                 supercharged coinbase" ;
            [%log internal] "Get_snark_work_for_pending_transactions" ;
            let partitions = Scan_state.partition_if_overflowing t.scan_state in
            let work_to_do =
              Scan_state.work_statements_for_new_diff t.scan_state
            in
            let completed_works_seq, proof_count =
              List.fold_until work_to_do ~init:(Sequence.empty, 0)
                ~f:(fun (seq, count) w ->
                  match get_completed_work w with
                  | Some cw_checked ->
                      let fee = Transaction_snark_work.Checked.fee cw_checked in
                      let prover =
                        Transaction_snark_work.Checked.prover cw_checked
                      in
                      (*If new provers can't pay the account-creation-fee then discard
                        their work unless their fee is zero in which case their account
                        won't be created. This is to encourage using an existing accounts
                        for snarking.
                        This also imposes new snarkers to have a min fee until one of
                        their snarks are purchased and their accounts get created*)
                      if
                        Currency.Fee.(fee = zero)
                        || Currency.Fee.(
                             fee >= constraint_constants.account_creation_fee)
                        || not (is_new_account prover)
                      then
                        Continue
                          ( Sequence.append seq (Sequence.singleton cw_checked)
                          , One_or_two.length
                              (Transaction_snark_work.Checked.proofs cw_checked)
                            + count )
                      else (
                        [%log debug]
                          ~metadata:
                            [ ("prover", Public_key.Compressed.to_yojson prover)
                            ; ( "work_ids"
                              , Transaction_snark_work.Statement.compact_json w
                              )
                            ; ("snark_fee", Currency.Fee.to_yojson fee)
                            ; ( "account_creation_fee"
                              , Currency.Fee.to_yojson
                                  constraint_constants.account_creation_fee )
                            ]
                          !"Staged_ledger_diff creation: Snark fee $snark_fee \
                            insufficient to create the snark worker account" ;
                        [%log internal] "@block_metadata"
                          ~metadata:
                            [ ("interrupt_get_completed_work_at", `Int count)
                            ; ( "interrupt_get_completed_work_reason"
                              , `String
                                  "Snark fee insufficient to create snark \
                                   worker account" )
                            ; ( "interrupt_get_completed_work_ids"
                              , Transaction_snark_work.Statement.compact_json w
                              )
                            ] ;
                        Stop (seq, count) )
                  | None ->
                      [%log debug]
                        ~metadata:
                          [ ( "work_ids"
                            , Transaction_snark_work.Statement.compact_json w )
                          ]
                        !"Staged_ledger_diff creation: No snark work found for \
                          $work_ids" ;
                      [%log internal] "@block_metadata"
                        ~metadata:
                          [ ("interrupt_get_completed_work_at", `Int count)
                          ; ( "interrupt_get_completed_work_reason"
                            , `String "Snark work for statement not found" )
                          ; ( "interrupt_get_completed_work_ids"
                            , Transaction_snark_work.Statement.compact_json w )
                          ] ;
                      Stop (seq, count) )
                ~finish:Fn.id
            in
            [%log internal] "@metadata"
              ~metadata:
                [ ("work_to_do_count", `Int (List.length work_to_do))
                ; ("proof_count", `Int proof_count)
                ] ;
            [%log internal] "Validate_and_apply_transactions" ;
            let apply =
              Transaction_validator.apply_transaction_first_pass
                ~constraint_constants ~global_slot packing_ledger
                ~txn_state_view:current_state_view
                ~signature_kind:Mina_signature_kind.t_DEPRECATED
            in
            (* Transactions in reverse order for faster removal if there is no
               space when creating the diff *)
            let valid_on_this_ledger, invalid_on_this_ledger =
              Sequence.fold_until transactions_by_fee
                ~init:
                  (Application_state.Valid_user_command.init
                     ?zkapp_limit:zkapp_cmd_limit
                     ~total_limit:(Scan_state.free_space t.scan_state) )
                ~f:
                  (Application_state.Valid_user_command.try_applying_txn ~apply
                     ~logger )
                ~finish:(fun state -> (state.valid_seq, state.invalid))
            in
            [%log internal] "Generate_staged_ledger_diff" ;
            let diff, log =
              O1trace.sync_thread "generate_staged_ledger_diff" (fun () ->
                  generate ~constraint_constants completed_works_seq
                    valid_on_this_ledger ~receiver:coinbase_receiver
                    ~is_coinbase_receiver_new ~supercharge_coinbase partitions )
            in
            let summaries = List.map ~f:fst log in
            [%log internal] "@block_metadata"
              ~metadata:
                [ ("proof_count", `Int proof_count)
                ; ("txn_count", `Int (Sequence.length valid_on_this_ledger))
                ; ( "diff_log"
                  , Diff_creation_log.summary_list_to_yojson summaries )
                ] ;
            [%log internal] "Generate_staged_ledger_diff_done" ;
            let%map diff =
              (* Fill in the statuses for commands. *)
              with_non_hashing_ledger t.ledger ~f:(fun status_ledger ->
                  Pre_diff_info.compute_statuses ~constraint_constants ~diff
                    ~coinbase_amount:
                      (Option.value_exn
                         (coinbase_amount ~constraint_constants
                            ~supercharge_coinbase ) )
                    ~coinbase_receiver ~global_slot
                    ~txn_state_view:current_state_view ~ledger:status_ledger )
            in
            let summaries, detailed = List.unzip log in
            [%log debug]
              "Number of proofs ready for purchase: $proof_count Number of \
               user commands ready to be included: $txn_count Diff creation \
               log: $diff_log"
              ~metadata:
                [ ("proof_count", `Int proof_count)
                ; ("txn_count", `Int (Sequence.length valid_on_this_ledger))
                ; ( "diff_log"
                  , Diff_creation_log.summary_list_to_yojson summaries )
                ] ;
            if log_block_creation then
              [%log debug] "Detailed diff creation log: $diff_log"
                ~metadata:
                  [ ( "diff_log"
                    , Diff_creation_log.detail_list_to_yojson
                        (List.map ~f:List.rev detailed) )
                  ] ;
            ( { Staged_ledger_diff.With_valid_signatures_and_proofs.diff }
            , invalid_on_this_ledger ) ) )
end

include T

module For_tests = struct
  module Application_state = Application_state
end

module Test_helpers = struct
  let constraint_constants =
    Genesis_constants.For_unit_tests.Constraint_constants.t

  let dummy_state_and_view ?global_slot () =
    let state =
      let consensus_constants =
        let genesis_constants = Genesis_constants.For_unit_tests.t in
        Consensus.Constants.create ~constraint_constants
          ~protocol_constants:genesis_constants.protocol
      in
      let compile_time_genesis =
        let open Staged_ledger_diff in
        (*not using Precomputed_values.for_unit_test because of dependency cycle*)
        Mina_state.Genesis_protocol_state.t
          ~genesis_ledger:
            (Consensus.Genesis_data.Ledger.to_hashed
               Genesis_ledger.for_unit_tests )
          ~genesis_epoch_data:
            (Consensus.Genesis_data.Epoch.to_hashed
               Consensus.Genesis_data.Epoch.for_unit_tests )
          ~constraint_constants ~fork:Genesis_constants.For_unit_tests.t.fork
          ~consensus_constants ~genesis_body_reference
      in
      compile_time_genesis.data
    in
    let state_with_global_slot =
      match global_slot with
      | None ->
          state
      | Some global_slot ->
          (*Protocol state views are always from previous block*)
          let prev_global_slot =
            Option.value ~default:Mina_numbers.Global_slot_since_genesis.zero
              (Mina_numbers.Global_slot_since_genesis.sub global_slot
                 Mina_numbers.Global_slot_span.one )
          in
          let consensus_state =
            Consensus.Proof_of_stake.Exported.Consensus_state.Unsafe
            .dummy_advance
              (Mina_state.Protocol_state.consensus_state state)
              ~new_global_slot_since_genesis:prev_global_slot
              ~increase_epoch_count:false
          in
          let body =
            Mina_state.Protocol_state.Body.For_tests.with_consensus_state
              (Mina_state.Protocol_state.body state)
              consensus_state
          in
          Mina_state.Protocol_state.create
            ~previous_state_hash:
              (Mina_state.Protocol_state.previous_state_hash state)
            ~body
    in
    ( state_with_global_slot
    , Mina_state.Protocol_state.Body.view
        (Mina_state.Protocol_state.body state_with_global_slot) )

  let dummy_state_view ?global_slot () =
    dummy_state_and_view ?global_slot () |> snd

  let update_coinbase_stack_and_get_data_impl =
    update_coinbase_stack_and_get_data_impl
end

let%test_module "staged ledger tests" =
  ( module struct
    module Sl = T
    open Test_helpers

    let () =
      Backtrace.elide := false ;
      Async.Scheduler.set_record_backtraces true

    let self_pk =
      Quickcheck.random_value ~seed:(`Deterministic "self_pk")
        Public_key.Compressed.gen

    let coinbase_receiver_keypair =
      Quickcheck.random_value ~seed:(`Deterministic "receiver_pk") Keypair.gen

    let coinbase_receiver =
      Public_key.compress coinbase_receiver_keypair.public_key

    let proof_level = Genesis_constants.For_unit_tests.Proof_level.t

    let genesis_constants = Genesis_constants.For_unit_tests.t

    let constraint_constants =
      Genesis_constants.For_unit_tests.Constraint_constants.t

    let zkapp_cmd_limit_hardcap = 200

    let logger = Logger.null ()

    let `VK vk, `Prover zkapp_prover =
      Transaction_snark.For_tests.create_trivial_snapp ()

    let vk = Async.Thread_safe.block_on_async_exn (fun () -> vk)

    let verifier =
      Async.Thread_safe.block_on_async_exn (fun () ->
          Verifier.For_tests.default ~constraint_constants ~logger ~proof_level
            () )

    let find_vk ledger =
      Zkapp_command.Verifiable.load_vk_from_ledger ~get:(Ledger.get ledger)
        ~location_of_account:(Ledger.location_of_account ledger)

    let supercharge_coinbase ~ledger ~winner ~global_slot =
      (*using staged ledger to confirm coinbase amount is correctly generated*)
      let epoch_ledger =
        Sparse_ledger.of_ledger_subset_exn ledger
          (List.map [ winner ] ~f:(fun k ->
               Account_id.create k Token_id.default ) )
      in
      Sl.can_apply_supercharged_coinbase_exn ~winner ~global_slot ~epoch_ledger

    (* Functor for testing with different instantiated staged ledger modules. *)
    let create_and_apply_with_state_body_hash
        ~(current_state_view : Zkapp_precondition.Protocol_state.View.t)
        ~global_slot ~state_and_body_hash ~signature_kind ?zkapp_cmd_limit
        ?(coinbase_receiver = coinbase_receiver) ?(winner = self_pk) sl txns
        stmt_to_work =
      let open Deferred.Let_syntax in
      let supercharge_coinbase =
        supercharge_coinbase ~ledger:(Sl.ledger !sl) ~winner ~global_slot
      in
      let diff =
        Sl.create_diff ~constraint_constants ~global_slot !sl ~logger
          ~current_state_view ~transactions_by_fee:txns
          ~get_completed_work:stmt_to_work ~supercharge_coinbase
          ~coinbase_receiver ~zkapp_cmd_limit
      in
      let diff, _invalid_txns =
        match diff with
        | Ok x ->
            x
        | Error e ->
            Error.raise (Pre_diff_info.Error.to_error e)
      in
      let diff' = Staged_ledger_diff.forget diff in
      let%map ( `Ledger_proof ledger_proof
              , `Staged_ledger sl'
              , `Accounts_created _
              , `Pending_coinbase_update (advance, pc_update)
              , `Staged_total_supply staged_total_supply ) =
        match%map
          Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
            ~constraint_constants ~global_slot !sl diff' ~logger ~verifier
            ~get_completed_work:(Fn.const None) ~current_state_view
            ~state_and_body_hash ~coinbase_receiver ~supercharge_coinbase
            ~zkapp_cmd_limit_hardcap ~signature_kind
        with
        | Ok x ->
            x
        | Error e ->
            Error.raise (Sl.Staged_ledger_error.to_error e)
      in
      let hash = Sl.hash sl' in
      assert (Staged_ledger_hash.equal hash (Sl.hash sl')) ;
      sl := sl' ;
      ( ledger_proof
      , diff'
      , advance
      , pc_update
      , supercharge_coinbase
      , staged_total_supply )

    let create_and_apply ?(coinbase_receiver = coinbase_receiver)
        ?(winner = self_pk) ~global_slot ~protocol_state_view
        ~state_and_body_hash ~signature_kind sl txns stmt_to_work =
      let open Deferred.Let_syntax in
      let%map ledger_proof, diff, _, _, _, _ =
        create_and_apply_with_state_body_hash ~coinbase_receiver ~winner
          ~current_state_view:protocol_state_view ~global_slot
          ~state_and_body_hash sl txns stmt_to_work ~signature_kind
      in
      (ledger_proof, diff)

    module Transfer = Mina_ledger.Ledger_transfer.Make (Ledger) (Ledger)

    (* Run the given function inside of the Deferred monad, with a staged
         ledger and a separate test ledger, after applying the given
         init_state to both. In the below tests we apply the same commands to
         the staged and test ledgers, and verify they are in the same state.
    *)
    let async_with_given_ledger ledger
        (f :
             snarked_ledger:Ledger.t
          -> Sl.t ref
          -> Ledger.Mask.Attached.t
          -> unit Deferred.t ) =
      let casted = Ledger.Any_ledger.cast (module Ledger) ledger in
      let test_mask =
        Ledger.Maskable.register_mask casted
          (Ledger.Mask.create ~depth:(Ledger.depth ledger) ())
      in
      let snarked_ledger_mask =
        Ledger.Maskable.register_mask casted
          (Ledger.Mask.create ~depth:(Ledger.depth ledger) ())
      in
      let sl = ref @@ Sl.create_exn ~constraint_constants ~ledger in
      Async.Thread_safe.block_on_async_exn (fun () ->
          f ~snarked_ledger:snarked_ledger_mask sl test_mask ) ;
      ignore @@ Ledger.Maskable.unregister_mask_exn ~loc:__LOC__ test_mask

    (* populate the ledger from an initial state before running the function *)
    let async_with_ledgers ledger_init_state
        (f :
             snarked_ledger:Ledger.t
          -> Sl.t ref
          -> Ledger.Mask.Attached.t
          -> unit Deferred.t ) =
      Ledger.with_ephemeral_ledger ~depth:constraint_constants.ledger_depth
        ~f:(fun ledger ->
          Ledger.apply_initial_ledger_state ledger ledger_init_state ;
          async_with_given_ledger ledger f )

    (* Assert the given staged ledger is in the correct state after applying
         the first n user commands passed to the given base ledger. Checks the
         states of the block producer account and user accounts but ignores
         snark workers for simplicity. *)
    let assert_ledger :
           Ledger.t
        -> coinbase_cost:Currency.Fee.t
        -> global_slot:Mina_numbers.Global_slot_since_genesis.t
        -> protocol_state_view:Zkapp_precondition.Protocol_state.View.t
        -> signature_kind:Mina_signature_kind.t
        -> Sl.t
        -> User_command.Valid.t list
        -> int
        -> Account_id.t list
        -> unit =
     fun test_ledger ~coinbase_cost ~global_slot ~protocol_state_view
         ~signature_kind staged_ledger cmds_all cmds_used pks_to_check ->
      let producer_account_id =
        Account_id.create coinbase_receiver Token_id.default
      in
      let producer_account =
        Option.bind
          (Ledger.location_of_account test_ledger producer_account_id)
          ~f:(Ledger.get test_ledger)
      in
      let is_producer_acc_new = Option.is_none producer_account in
      let old_producer_balance =
        Option.value_map producer_account ~default:Currency.Balance.zero
          ~f:(fun a -> a.balance)
      in
      let apply_cmds cmds =
        cmds
        |> List.map ~f:(fun cmd ->
               Transaction.Command (User_command.forget_check cmd) )
        |> Ledger.apply_transactions ~signature_kind ~constraint_constants
             ~global_slot ~txn_state_view:protocol_state_view test_ledger
        |> Or_error.ignore_m
      in
      Or_error.ok_exn @@ apply_cmds @@ List.take cmds_all cmds_used ;
      let get_account_exn ledger pk =
        Option.value_exn
          (Option.bind
             (Ledger.location_of_account ledger pk)
             ~f:(Ledger.get ledger) )
      in
      (* Check the user accounts in the updated staged ledger are as
         expected.
      *)
      List.iter pks_to_check ~f:(fun pk ->
          let expect = get_account_exn test_ledger pk in
          let actual = get_account_exn (Sl.ledger staged_ledger) pk in
          [%test_result: Account.t] ~expect actual ) ;
      (* We only test that the block producer got the coinbase reward here, since calculating the exact correct amount depends on the snark fees and tx fees. *)
      let producer_balance_with_coinbase =
        (let open Option.Let_syntax in
        let%bind total_cost =
          if is_producer_acc_new then
            Currency.Fee.add coinbase_cost
              constraint_constants.account_creation_fee
          else Some coinbase_cost
        in
        let%bind reward =
          Currency.Amount.(
            sub constraint_constants.coinbase_amount (of_fee total_cost))
        in
        Currency.Balance.add_amount old_producer_balance reward)
        |> Option.value_exn
      in
      let new_producer_balance =
        (get_account_exn (Sl.ledger staged_ledger) producer_account_id).balance
      in
      assert (
        Currency.Balance.(
          new_producer_balance >= producer_balance_with_coinbase) )

    let work_fee = constraint_constants.account_creation_fee

    (* Deterministically compute a prover public key from a snark work statement. *)
    let stmt_to_prover :
        Transaction_snark_work.Statement.t -> Public_key.Compressed.t =
     fun stmts ->
      let prover_seed =
        One_or_two.fold stmts ~init:"P" ~f:(fun p stmt ->
            p
            ^ Frozen_ledger_hash.to_bytes stmt.target.first_pass_ledger
            ^ Frozen_ledger_hash.to_bytes stmt.target.second_pass_ledger )
      in
      Quickcheck.random_value ~seed:(`Deterministic prover_seed)
        Public_key.Compressed.gen

    let proofs ~fee ~prover (stmts : Transaction_snark_work.Statement.t) :
        Ledger_proof.Cached.t One_or_two.t =
      let sok_message = Sok_message.create ~fee ~prover in
      let sok_digest = Sok_message.digest sok_message in
      One_or_two.map stmts ~f:(fun statement ->
          Ledger_proof.Cached.create ~statement ~sok_digest
            ~proof:(Lazy.force Proof.For_tests.transaction_dummy_tag) )

    let stmt_to_work_random_prover (stmts : Transaction_snark_work.Statement.t)
        : Transaction_snark_work.Checked.t option =
      let prover = stmt_to_prover stmts in
      let fee = work_fee in
      Some
        (Transaction_snark_work.Checked.create_unsafe
           { fee; proofs = proofs ~fee ~prover stmts; prover } )

    let stmt_to_work_zero_fee ~prover
        (stmts : Transaction_snark_work.Statement.t) :
        Transaction_snark_work.Checked.t option =
      let fee = Currency.Fee.zero in
      Some
        (Transaction_snark_work.Checked.create_unsafe
           { fee; proofs = proofs ~fee ~prover stmts; prover } )

    (* Fixed public key for when there is only one snark worker. *)
    let snark_worker_pk =
      Quickcheck.random_value ~seed:(`Deterministic "snark worker")
        Public_key.Compressed.gen

    let stmt_to_work_one_prover (stmts : Transaction_snark_work.Statement.t) :
        Transaction_snark_work.Checked.t option =
      let fee = work_fee in
      let prover = snark_worker_pk in
      Some
        (Transaction_snark_work.Checked.create_unsafe
           { fee; proofs = proofs ~fee ~prover stmts; prover } )

    let coinbase_first_prediff = function
      | Staged_ledger_diff.At_most_two.Zero ->
          (0, [])
      | One None ->
          (1, [])
      | One (Some ft) ->
          (1, [ ft ])
      | Two None ->
          (2, [])
      | Two (Some (ft, None)) ->
          (2, [ ft ])
      | Two (Some (ft1, Some ft2)) ->
          (2, [ ft1; ft2 ])

    let coinbase_second_prediff = function
      | Staged_ledger_diff.At_most_one.Zero ->
          (0, [])
      | One None ->
          (1, [])
      | One (Some ft) ->
          (1, [ ft ])

    let coinbase_count (sl_diff : Staged_ledger_diff.t) =
      (coinbase_first_prediff (fst sl_diff.diff).coinbase |> fst)
      + Option.value_map ~default:0 (snd sl_diff.diff) ~f:(fun d ->
            coinbase_second_prediff d.coinbase |> fst )

    let coinbase_cost (sl_diff : Staged_ledger_diff.t) =
      let coinbase_fts =
        (coinbase_first_prediff (fst sl_diff.diff).coinbase |> snd)
        @ Option.value_map ~default:[] (snd sl_diff.diff) ~f:(fun d ->
              coinbase_second_prediff d.coinbase |> snd )
      in
      List.fold coinbase_fts ~init:Currency.Fee.zero ~f:(fun total ft ->
          Currency.Fee.add total ft.fee |> Option.value_exn )

    let () =
      Async.Scheduler.set_record_backtraces true ;
      Backtrace.elide := false

    (* The tests are still very slow, so we set ~trials very low for all the
       QuickCheck tests. We may be able to turn them up after #2759 and/or #2760
       happen.
    *)

    (* Get the public keys from a ledger init state. *)
    let init_pks (init : Ledger.init_state) =
      Array.to_sequence init
      |> Sequence.map ~f:(fun (kp, _, _, _) ->
             Account_id.create
               (Public_key.compress kp.public_key)
               Token_id.default )
      |> Sequence.to_list

    (* Fee excess at top level ledger proofs should always be zero *)
    let transaction_capacity =
      Int.pow 2 constraint_constants.transaction_capacity_log_2

    (* Abstraction for the pattern of taking a list of commands and applying it
       in chunks up to a given max size. *)
    let rec iter_cmds_acc :
           User_command.Valid.t list (** All the commands to apply. *)
        -> int option list
           (** A list of chunk sizes. If a chunk's size is None, apply as many
            commands as possible. *)
        -> 'acc
        -> (   User_command.Valid.t list (** All commands remaining. *)
            -> int option (* Current chunk size. *)
            -> User_command.Valid.t Sequence.t
               (* Sequence of commands to apply. *)
            -> 'acc
            -> (Staged_ledger_diff.t * 'acc) Deferred.t )
        -> 'acc Deferred.t =
     fun cmds cmd_iters acc f ->
      match cmd_iters with
      | [] ->
          Deferred.return acc
      | count_opt :: counts_rest ->
          let cmds_this_iter_max =
            match count_opt with
            | None ->
                cmds
            | Some count ->
                assert (count <= List.length cmds) ;
                List.take cmds count
          in
          let%bind diff, acc' =
            f cmds count_opt (Sequence.of_list cmds_this_iter_max) acc
          in
          let cmds_applied_count =
            List.length @@ Staged_ledger_diff.commands diff
          in
          iter_cmds_acc (List.drop cmds cmds_applied_count) counts_rest acc' f

    (** Generic test framework. *)
    let test_simple :
           global_slot:int
        -> signature_kind:Mina_signature_kind.t
        -> Account_id.t list
        -> User_command.Valid.t list
        -> int option list
        -> Sl.t ref
        -> ?expected_proof_count:int option (*Number of ledger proofs expected*)
        -> ?allow_failures:bool
        -> ?check_snarked_ledger_transition:bool
        -> snarked_ledger:Ledger.t
        -> Ledger.Mask.Attached.t
        -> [ `One_prover | `Many_provers ]
        -> (   Transaction_snark_work.Statement.t
            -> Transaction_snark_work.Checked.t option )
        -> unit Deferred.t =
     fun ~global_slot ~signature_kind account_ids_to_check cmds cmd_iters sl
         ?(expected_proof_count = None) ?(allow_failures = false)
         ?(check_snarked_ledger_transition = false) ~snarked_ledger test_mask
         provers stmt_to_work ->
      let global_slot =
        Mina_numbers.Global_slot_since_genesis.of_int global_slot
      in
      let state_tbl = State_hash.Table.create () in
      (*Add genesis state to the table*)
      let genesis, _ = dummy_state_and_view () in
      let state_hash = (Mina_state.Protocol_state.hashes genesis).state_hash in
      State_hash.Table.add state_tbl ~key:state_hash ~data:genesis |> ignore ;
      let%map `Proof_count total_ledger_proofs, _ =
        iter_cmds_acc cmds cmd_iters
          (`Proof_count 0, `Slot global_slot)
          (fun cmds_left count_opt cmds_this_iter
               (`Proof_count proof_count, `Slot global_slot) ->
            let current_state, current_view =
              dummy_state_and_view ~global_slot ()
            in
            let state_hash =
              (Mina_state.Protocol_state.hashes current_state).state_hash
            in
            State_hash.Table.add state_tbl ~key:state_hash ~data:current_state
            |> ignore ;
            let%bind ledger_proof, diff =
              create_and_apply ~global_slot ~protocol_state_view:current_view
                ~state_and_body_hash:
                  ( state_hash
                  , (Mina_state.Protocol_state.hashes current_state)
                      .state_body_hash |> Option.value_exn )
                ~signature_kind sl cmds_this_iter stmt_to_work
            in
            [%test_eq: string]
              (Bin_prot.Writer.to_string Sl.Scan_state.bin_writer_stable
                 !sl.scan_state )
              (Binable.to_string
                 (module Sl.Scan_state.Stable.Latest)
                 (Sl.Scan_state.read_all_proofs_from_disk !sl.scan_state) ) ;
            List.iter (Staged_ledger_diff.commands diff) ~f:(fun c ->
                match With_status.status c with
                | Applied ->
                    ()
                | Failed ftl ->
                    if not allow_failures then
                      failwith
                        (sprintf
                           "Transaction application failed for command %s. \
                            Failures %s"
                           ( User_command.to_yojson (With_status.data c)
                           |> Yojson.Safe.to_string )
                           ( Transaction_status.Failure.Collection.to_yojson ftl
                           |> Yojson.Safe.to_string ) ) ) ;
            let do_snarked_ledger_transition proof_opt =
              let apply_first_pass =
                Ledger.apply_transaction_first_pass ~signature_kind
                  ~constraint_constants
              in
              let apply_second_pass = Ledger.apply_transaction_second_pass in
              let get_state state_hash =
                Ok (State_hash.Table.find_exn state_tbl state_hash)
              in
              let%bind () =
                match proof_opt with
                | Some proof ->
                    (*update snarked ledger with the transactions in the most recently emitted proof*)
                    let%map res =
                      Sl.Scan_state.get_snarked_ledger_async
                        ~ledger:snarked_ledger ~get_protocol_state:get_state
                        ~apply_first_pass ~apply_second_pass ~signature_kind
                        !sl.scan_state
                    in
                    let target_snarked_ledger =
                      Mina_state.Snarked_ledger_state.snarked_ledger_hash
                        (Ledger_proof.Cached.statement proof)
                    in
                    [%test_eq: Ledger_hash.t] target_snarked_ledger
                      (Ledger.merkle_root snarked_ledger) ;
                    Or_error.ok_exn res
                | None ->
                    Deferred.return ()
              in
              (*Check snarked_ledger to staged_ledger transition*)
              let casted =
                Ledger.Any_ledger.cast (module Ledger) snarked_ledger
              in
              let sl_of_snarked_ledger =
                Ledger.Maskable.register_mask casted
                  (Ledger.Mask.create ~depth:(Ledger.depth snarked_ledger) ())
              in
              let protocol_states =
                Sl.Scan_state.required_state_hashes !sl.scan_state
                |> Set.to_list
                |> List.map ~f:(fun hash ->
                       State_hash.Table.find_exn state_tbl hash
                       |> With_hash.of_data
                            ~hash_data:Mina_state.Protocol_state.hashes )
              in
              let of_stable ~check ~pending_coinbases =
                Sl.of_stable ~logger ~constraint_constants ~signature_kind
                  ~proof_cache_db:(Proof_cache_tag.For_tests.create_db ())
                  ~check ~snarked_ledger:sl_of_snarked_ledger
                  ~expected_hash:(Sl.hash !sl) ~protocol_states
                  ~pending_coinbases
                  (Sl.Scan_state.read_all_proofs_from_disk !sl.scan_state)
              in
              let pending_transactions =
                Sl.Scan_state.For_tests.pending_transactions !sl.scan_state
              in
              let replay_witnesses ~ledgers =
                Sl.Scan_state.replay_witnesses ~constraint_constants
                  ~signature_kind ~get_protocol_state:get_state
                  ~find_ledger:(fun hash ->
                    List.find ledgers ~f:(fun ledger ->
                        Ledger_hash.equal hash (Ledger.merkle_root ledger) ) )
                  !sl.scan_state
                  (List.last_exn pending_transactions)
              in
              let check_replayed_witnesses ~ledgers =
                let replayed = Or_error.ok_exn (replay_witnesses ~ledgers) in
                let to_string =
                  Binable.to_string (module Sparse_ledger.Stable.Latest)
                in
                List.iter replayed
                  ~f:(fun
                       ( (job : Sl.Scan_state.Transaction_with_witness.t)
                       , { first_pass; second_pass } )
                     ->
                    assert (
                      String.equal (to_string first_pass)
                        (to_string job.first_pass_ledger_witness) ) ;
                    assert (
                      String.equal (to_string second_pass)
                        (to_string job.second_pass_ledger_witness) ) ) ;
                List.map replayed ~f:fst
              in
              let replayed =
                check_replayed_witnesses ~ledgers:[ sl_of_snarked_ledger ]
              in
              assert (
                List.equal phys_equal pending_transactions
                  (List.drop replayed
                     (List.length replayed - List.length pending_transactions) ) ) ;
              assert (Or_error.is_error (replay_witnesses ~ledgers:[])) ;
              let%bind () =
                Deferred.List.iter
                  [ `Trusted; `Untrusted verifier ]
                  ~f:(fun check ->
                    let%map result =
                      of_stable ~check
                        ~pending_coinbases:!sl.pending_coinbase_collection
                    in
                    let result = Or_error.ok_exn result in
                    [%test_eq: Staged_ledger_hash.t] (Sl.hash result)
                      (Sl.hash !sl) ;
                    let replayed =
                      check_replayed_witnesses
                        ~ledgers:
                          (List.map
                             (Sl.snarked_ledgers_below result)
                             ~f:Immutable_ledger.unsafe_to_ledger )
                    in
                    assert (
                      phys_equal (List.last_exn replayed)
                        (List.last_exn pending_transactions) ) )
              in
              let%map mismatching =
                of_stable ~check:(`Untrusted verifier)
                  ~pending_coinbases:
                    ( Pending_coinbase.create
                        ~depth:constraint_constants.pending_coinbase_depth
                        ~ring_size:
                          (Genesis_constants.Constraint_constants
                           .pending_coinbase_ring_size constraint_constants )
                        ()
                    |> Or_error.ok_exn )
              in
              assert (Or_error.is_error mismatching) ;
              ignore
                (Ledger.unregister_mask_exn sl_of_snarked_ledger ~loc:__LOC__)
            in
            let%bind () =
              if check_snarked_ledger_transition then
                do_snarked_ledger_transition ledger_proof
              else Deferred.return ()
            in
            let proof_count' =
              Option.value_map ~default:proof_count
                ~f:(fun _ -> proof_count + 1)
                ledger_proof
            in
            let cmds_applied_this_iter =
              List.length @@ Staged_ledger_diff.commands diff
            in
            let cb = coinbase_count diff in
            ( match provers with
            | `One_prover ->
                assert (cb = 1)
            | `Many_provers ->
                assert (cb > 0 && cb < 3) ) ;
            ( match count_opt with
            | Some _ ->
                (* There is an edge case where cmds_applied_this_iter = 0, when
                   there is only enough space for coinbase transactions. *)
                assert (cmds_applied_this_iter <= Sequence.length cmds_this_iter) ;
                let commands_in_ledger =
                  List.map (Staged_ledger_diff.commands diff)
                    ~f:(fun { With_status.data; _ } -> data)
                in
                let commands_applied =
                  Sequence.take cmds_this_iter cmds_applied_this_iter
                  |> Sequence.map ~f:User_command.forget_check
                  |> Sequence.to_list
                in
                assert (
                  List.equal
                    User_command.equal_ignoring_proofs_and_hashes_and_aux
                    commands_in_ledger commands_applied )
            | None ->
                () ) ;
            let coinbase_cost = coinbase_cost diff in
            assert_ledger test_mask ~coinbase_cost ~global_slot
              ~protocol_state_view:current_view ~signature_kind !sl cmds_left
              cmds_applied_this_iter account_ids_to_check ;
            (*increment global slots to simulate multiple blocks*)
            return
              ( diff
              , ( `Proof_count proof_count'
                , `Slot
                    (Mina_numbers.Global_slot_since_genesis.succ global_slot) )
              ) )
      in
      (*Should have enough blocks to generate at least expected_proof_count
        proofs*)
      if Option.is_some expected_proof_count then
        assert (total_ledger_proofs = Option.value_exn expected_proof_count)

    (* How many blocks do we need to fully exercise the ledger
       behavior and produce one ledger proof *)
    let min_blocks_for_first_snarked_ledger_generic =
      (constraint_constants.transaction_capacity_log_2 + 1)
      * (constraint_constants.work_delay + 1)
      + 1

    (* n-1 extra blocks for n ledger proofs since we are already producing one
       proof *)
    let max_blocks_for_coverage n =
      min_blocks_for_first_snarked_ledger_generic + n - 1

    (** Generator for when we always have enough commands to fill all slots. *)

    let gen_at_capacity ~signature_kind :
        (Ledger.init_state * User_command.Valid.t list * int option list)
        Quickcheck.Generator.t =
      let open Quickcheck.Generator.Let_syntax in
      let%bind ledger_init_state = Ledger.gen_initial_ledger_state in
      let%bind iters = Int.gen_incl 1 (max_blocks_for_coverage 0) in
      let num_cmds = transaction_capacity * iters in
      let%bind cmds =
        User_command.Valid.Gen.sequence ~length:num_cmds
          ~sign_type:(`Real signature_kind) ledger_init_state
      in
      assert (List.length cmds = num_cmds) ;
      return (ledger_init_state, cmds, List.init iters ~f:(Fn.const None))

    let gen_zkapps ?ledger_init_state ?failure ~num_zkapps zkapps_per_iter :
        (Ledger.t * User_command.Valid.t list * int option list)
        Quickcheck.Generator.t =
      let open Quickcheck.Generator.Let_syntax in
      let%bind zkapp_command_and_fee_payer_keypairs, ledger =
        Mina_generators.User_command_generators
        .sequence_zkapp_command_with_ledger ?ledger_init_state
          ~max_token_updates:1 ~length:num_zkapps ~vk ?failure
          ~constraint_constants ~genesis_constants ()
      in
      let zkapps =
        List.map zkapp_command_and_fee_payer_keypairs ~f:(function
          | Zkapp_command zkapp_command_valid, _fee_payer_keypair, keymap ->
              let zkapp_command_with_auths =
                Async.Thread_safe.block_on_async_exn (fun () ->
                    Zkapp_command_builder.replace_authorizations ~keymap
                      (Zkapp_command.Valid.forget zkapp_command_valid) )
              in
              let valid_zkapp_command_with_auths : Zkapp_command.Valid.t =
                match
                  Zkapp_command.Valid.For_tests.to_valid ~failed:false
                    ~find_vk:(find_vk ledger) zkapp_command_with_auths
                with
                | Ok ps ->
                    ps
                | Error err ->
                    Error.raise
                    @@ Error.tag ~tag:"Could not create Zkapp_command.Valid.t"
                         err
              in
              User_command.Zkapp_command valid_zkapp_command_with_auths
          | Signed_command _, _, _ ->
              failwith "Expected a Zkapp_command, got a Signed command" )
      in
      assert (List.length zkapps = num_zkapps) ;
      return (ledger, zkapps, zkapps_per_iter)

    let gen_failing_zkapps_at_capacity :
        (Ledger.t * User_command.Valid.t list * int option list)
        Quickcheck.Generator.t =
      let open Quickcheck.Generator.Let_syntax in
      let%bind iters = Int.gen_incl 1 (max_blocks_for_coverage 0) in
      let num_zkapps = transaction_capacity * iters in
      gen_zkapps
        ~failure:
          Mina_generators.Zkapp_command_generators.Invalid_account_precondition
        ~num_zkapps
        (List.init iters ~f:(Fn.const None))

    let gen_zkapps_at_capacity :
        (Ledger.t * User_command.Valid.t list * int option list)
        Quickcheck.Generator.t =
      let open Quickcheck.Generator.Let_syntax in
      let%bind iters = Int.gen_incl 1 (max_blocks_for_coverage 0) in
      let num_zkapps = transaction_capacity * iters in
      gen_zkapps ~num_zkapps (List.init iters ~f:(Fn.const None))

    (*Same as gen_at_capacity except that the number of iterations[iters] is
      the function of [extra_block_count] and is same for all generated values*)
    let gen_zkapps_at_capacity_fixed_blocks extra_block_count :
        (Ledger.t * User_command.Valid.t list * int option list)
        Quickcheck.Generator.t =
      let iters = max_blocks_for_coverage extra_block_count in
      let num_zkapps = transaction_capacity * iters in
      gen_zkapps ~num_zkapps (List.init iters ~f:(Fn.const None))

    let gen_zkapps_below_capacity ?ledger_init_state ?(extra_blocks = false) ()
        :
        (Ledger.t * User_command.Valid.t list * int option list)
        Quickcheck.Generator.t =
      let open Quickcheck.Generator.Let_syntax in
      let iters_max =
        max_blocks_for_coverage 0 * if extra_blocks then 4 else 2
      in
      let iters_min = max_blocks_for_coverage 0 in
      let%bind iters = Int.gen_incl iters_min iters_max in
      (* see comment in gen_below_capacity for rationale *)
      let%bind zkapps_per_iter =
        Quickcheck.Generator.list_with_length iters
          (Int.gen_incl 1 ((transaction_capacity / 2) - 1))
      in
      let num_zkapps = List.fold zkapps_per_iter ~init:0 ~f:( + ) in
      gen_zkapps ?ledger_init_state ~num_zkapps
        (List.map ~f:Option.some zkapps_per_iter)

    (*Same as gen_at_capacity except that the number of iterations[iters] is
      the function of [extra_block_count] and is same for all generated values*)
    let gen_at_capacity_fixed_blocks ~signature_kind extra_block_count :
        (Ledger.init_state * User_command.Valid.t list * int option list)
        Quickcheck.Generator.t =
      let open Quickcheck.Generator.Let_syntax in
      let%bind ledger_init_state = Ledger.gen_initial_ledger_state in
      let iters = max_blocks_for_coverage extra_block_count in
      let total_cmds = transaction_capacity * iters in
      let%bind cmds =
        User_command.Valid.Gen.sequence ~length:total_cmds
          ~sign_type:(`Real signature_kind) ledger_init_state
      in
      assert (List.length cmds = total_cmds) ;
      return (ledger_init_state, cmds, List.init iters ~f:(Fn.const None))

    (* Generator for when we have less commands than needed to fill all slots. *)
    let gen_below_capacity ~signature_kind ?(extra_blocks = false) () =
      let open Quickcheck.Generator.Let_syntax in
      let%bind ledger_init_state = Ledger.gen_initial_ledger_state in
      let iters_max =
        max_blocks_for_coverage 0 * if extra_blocks then 4 else 2
      in
      let iters_min = max_blocks_for_coverage 0 in
      let%bind iters = Int.gen_incl iters_min iters_max in
      (* N.B. user commands per block is much less than transactions per block
         due to fee transfers and coinbases, especially with worse case number
         of provers, so in order to exercise not filling the scan state
         completely we always apply <= 1/2 transaction_capacity commands.
      *)
      let%bind cmds_per_iter =
        Quickcheck.Generator.list_with_length iters
          (Int.gen_incl 1 ((transaction_capacity / 2) - 1))
      in
      let total_cmds = List.fold cmds_per_iter ~init:0 ~f:( + ) in
      let%bind cmds =
        User_command.Valid.Gen.sequence ~length:total_cmds
          ~sign_type:(`Real signature_kind) ledger_init_state
      in
      assert (List.length cmds = total_cmds) ;
      return (ledger_init_state, cmds, List.map ~f:Option.some cmds_per_iter)

    let gen_all_user_commands_below_capacity ~signature_kind () =
      let open Quickcheck.Generator.Let_syntax in
      let%bind ledger_init_state, cmds, iters_signed_commands =
        gen_below_capacity ~signature_kind ()
      in
      let%bind ledger, zkapps, iters_zkapps =
        gen_zkapps_below_capacity ~ledger_init_state ()
      in
      Ledger.apply_initial_ledger_state ledger ledger_init_state ;
      let iters = iters_zkapps @ iters_signed_commands in
      let%map cmds =
        let rec go zkapps payments acc =
          match (zkapps, payments) with
          | [], [] ->
              return acc
          | [], payments ->
              return (payments @ acc)
          | zkapps, [] ->
              return (zkapps @ acc)
          | zkapps, payments ->
              let%bind n = Int.gen_incl 1 transaction_capacity in
              let%bind take_zkapps = Quickcheck.Generator.bool in
              if take_zkapps then
                let take_list, leave_list = List.split_n zkapps n in
                go leave_list payments (List.rev take_list @ acc)
              else
                let take_list, leave_list = List.split_n payments n in
                go zkapps leave_list (List.rev take_list @ acc)
        in
        go zkapps cmds []
      in
      (ledger, List.rev cmds, iters)

    let ledger_account_ids ledger =
      Ledger.to_list_sequential ledger |> List.map ~f:Account.identifier

    let%test_unit "Max throughput-ledger proof count-fixed blocks" =
      let signature_kind = Mina_signature_kind.Testnet in
      let expected_proof_count = 3 in
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2
            (gen_at_capacity_fixed_blocks ~signature_kind expected_proof_count)
            small_positive_int)
        ~sexp_of:
          [%sexp_of:
            ( Ledger.init_state
            * Mina_base.User_command.Valid.t list
            * int option list )
            * int]
        ~trials:1
        ~f:(fun ((ledger_init_state, cmds, iters), global_slot) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger sl test_mask ->
              test_simple ~global_slot ~signature_kind
                (init_pks ledger_init_state)
                cmds iters sl ~expected_proof_count:(Some expected_proof_count)
                test_mask ~snarked_ledger `Many_provers
                stmt_to_work_random_prover ) )

    let%test_unit "Max throughput" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2 (gen_at_capacity ~signature_kind) small_positive_int)
        ~sexp_of:
          [%sexp_of:
            ( Ledger.init_state
            * Mina_base.User_command.Valid.t list
            * int option list )
            * int]
        ~trials:15
        ~f:(fun ((ledger_init_state, cmds, iters), global_slot) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger sl test_mask ->
              test_simple ~global_slot ~signature_kind
                (init_pks ledger_init_state)
                cmds iters sl test_mask ~snarked_ledger `Many_provers
                stmt_to_work_random_prover ) )

    let%test_unit "Max_throughput (zkapps)" =
      (* limit trials to prevent too-many-open-files failure *)
      Quickcheck.test ~trials:3
        Quickcheck.Generator.(tuple2 gen_zkapps_at_capacity small_positive_int)
        ~f:(fun ((ledger, zkapps, iters), global_slot) ->
          async_with_given_ledger ledger (fun ~snarked_ledger sl test_mask ->
              let account_ids = ledger_account_ids ledger in
              test_simple ~global_slot
                ~signature_kind:Mina_signature_kind.Testnet account_ids zkapps
                iters sl test_mask ~snarked_ledger `Many_provers
                stmt_to_work_random_prover ) )

    let%test_unit "Max_throughput with zkApp transactions that may fail" =
      (* limit trials to prevent too-many-open-files failure *)
      Quickcheck.test ~trials:2
        Quickcheck.Generator.(
          tuple2 gen_failing_zkapps_at_capacity small_positive_int)
        ~f:(fun ((ledger, zkapps, iters), global_slot) ->
          async_with_given_ledger ledger (fun ~snarked_ledger sl test_mask ->
              let account_ids = ledger_account_ids ledger in
              test_simple ~global_slot
                ~signature_kind:Mina_signature_kind.Testnet account_ids zkapps
                iters ~allow_failures:true sl test_mask ~snarked_ledger
                `Many_provers stmt_to_work_random_prover ) )

    let%test_unit "Max throughput-ledger proof count-fixed blocks (zkApps)" =
      let expected_proof_count = 3 in
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2
            (gen_zkapps_at_capacity_fixed_blocks expected_proof_count)
            small_positive_int)
        ~trials:1
        ~f:(fun ((ledger, zkapps, iters), global_slot) ->
          async_with_given_ledger ledger (fun ~snarked_ledger sl test_mask ->
              let account_ids = ledger_account_ids ledger in
              test_simple ~global_slot
                ~signature_kind:Mina_signature_kind.Testnet account_ids zkapps
                iters sl ~expected_proof_count:(Some expected_proof_count)
                ~check_snarked_ledger_transition:true test_mask ~snarked_ledger
                `Many_provers stmt_to_work_random_prover ) )

    let%test_unit "Random number of commands (zkapp + signed command)" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2
            (gen_all_user_commands_below_capacity ~signature_kind ())
            small_positive_int)
        ~trials:3
        ~f:(fun ((ledger, cmds, iters), global_slot) ->
          async_with_given_ledger ledger (fun ~snarked_ledger sl test_mask ->
              let account_ids = ledger_account_ids ledger in
              test_simple ~global_slot ~signature_kind account_ids cmds iters sl
                test_mask ~snarked_ledger ~check_snarked_ledger_transition:true
                `Many_provers stmt_to_work_random_prover ) )

    let%test_unit "Be able to include random number of commands" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2 (gen_below_capacity ~signature_kind ()) small_positive_int)
        ~trials:3
        ~f:(fun ((ledger_init_state, cmds, iters), global_slot) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger sl test_mask ->
              test_simple ~global_slot ~signature_kind
                (init_pks ledger_init_state)
                cmds iters sl test_mask ~snarked_ledger `Many_provers
                stmt_to_work_random_prover ) )

    let%test_unit "Be able to include random number of commands (zkapps)" =
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2 (gen_zkapps_below_capacity ()) small_positive_int)
        ~trials:2
        ~f:(fun ((ledger, zkapps, iters), global_slot) ->
          async_with_given_ledger ledger (fun ~snarked_ledger sl test_mask ->
              let account_ids = ledger_account_ids ledger in
              test_simple ~global_slot
                ~signature_kind:Mina_signature_kind.Testnet account_ids zkapps
                iters sl test_mask ~snarked_ledger `Many_provers
                stmt_to_work_random_prover ) )

    let%test_unit "Be able to include random number of commands (One prover)" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2 (gen_below_capacity ~signature_kind ()) small_positive_int)
        ~trials:3
        ~f:(fun ((ledger_init_state, cmds, iters), global_slot) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger sl test_mask ->
              test_simple ~global_slot ~signature_kind
                (init_pks ledger_init_state)
                cmds iters sl test_mask ~snarked_ledger `One_prover
                stmt_to_work_one_prover ) )

    let%test_unit "Be able to include random number of commands (One prover, \
                   zkapps)" =
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2
            (gen_zkapps_below_capacity ~extra_blocks:true ())
            small_positive_int)
        ~trials:2
        ~f:(fun ((ledger, zkapps, iters), global_slot) ->
          async_with_given_ledger ledger (fun ~snarked_ledger sl test_mask ->
              let account_ids = ledger_account_ids ledger in
              test_simple ~global_slot
                ~signature_kind:Mina_signature_kind.Testnet account_ids zkapps
                iters sl test_mask ~snarked_ledger
                ~check_snarked_ledger_transition:true `One_prover
                stmt_to_work_one_prover ) )

    let%test_unit "Zero proof-fee should not create a fee transfer" =
      let signature_kind = Mina_signature_kind.Testnet in
      let fee = Currency.Fee.zero in
      let prover = snark_worker_pk in
      let stmt_to_work_zero_fee stmts =
        Some
          (Transaction_snark_work.Checked.create_unsafe
             { fee; proofs = proofs ~fee ~prover stmts; prover } )
      in
      let expected_proof_count = 3 in
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2
            (gen_at_capacity_fixed_blocks ~signature_kind expected_proof_count)
            small_positive_int)
        ~trials:3
        ~f:(fun ((ledger_init_state, cmds, iters), global_slot) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger sl test_mask ->
              let%map () =
                test_simple ~global_slot ~signature_kind
                  ~expected_proof_count:(Some expected_proof_count)
                  (init_pks ledger_init_state)
                  cmds iters sl test_mask ~snarked_ledger `One_prover
                  stmt_to_work_zero_fee
              in
              assert (
                Option.is_none
                  (Ledger.location_of_account (Sl.ledger !sl)
                     (Account_id.create snark_worker_pk Token_id.default) ) ) )
          )

    let compute_statuses ~ledger ~coinbase_amount ~global_slot diff =
      with_non_hashing_ledger ledger ~f:(fun status_ledger ->
          let diff =
            Pre_diff_info.compute_statuses ~constraint_constants ~diff
              ~coinbase_amount ~coinbase_receiver ~ledger:status_ledger
              ~global_slot
              ~txn_state_view:(dummy_state_view ~global_slot ())
            |> Result.map_error ~f:Pre_diff_info.Error.to_error
            |> Or_error.ok_exn
          in
          Staged_ledger_diff.forget { diff } )

    (* Statuses can only be computed for a valid diff, so a diff that puts
       commands after the coinbase is made from one that has them all before
       it. *)
    let move_last_command_to_second ~first_work_count
        ({ diff = first, _ } : Staged_ledger_diff.t) : Staged_ledger_diff.t =
      let commands, last =
        List.split_n first.commands (List.length first.commands - 1)
      in
      let completed_works, second_works =
        List.split_n first.completed_works first_work_count
      in
      { diff =
          ( { first with commands; completed_works }
          , Some
              { completed_works = second_works
              ; commands = last
              ; coinbase = Zero
              ; internal_command_statuses = []
              } )
      }

    let%test_unit "A diff can leave fees for its coinbase in the next tree" =
      let signature_kind = Mina_signature_kind.Testnet in
      let create_diff_spanning_partitions ~ledger ~coinbase_amount ~global_slot
          txns completed_works (partition : Sl.Scan_state.Space_partition.t) :
          Staged_ledger_diff.t * bool =
        let slots, job_count1 = partition.first in
        match partition.second with
        | None ->
            ( compute_statuses ~ledger ~coinbase_amount ~global_slot
              @@ ( { completed_works = List.take completed_works job_count1
                   ; commands = List.take txns (slots / 2)
                   ; coinbase = One None
                   ; internal_command_statuses = []
                   }
                 , None )
            , false )
        | Some (_, _) ->
            ( compute_statuses ~ledger ~coinbase_amount ~global_slot
                ( { completed_works = List.take completed_works job_count1
                  ; commands = List.take txns slots
                  ; coinbase = Zero
                  ; internal_command_statuses = []
                  }
                , Some
                    { completed_works = List.drop completed_works job_count1
                    ; commands = []
                    ; coinbase = One None
                    ; internal_command_statuses = []
                    } )
            , true )
      in
      let spanned = ref false in
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2 (gen_at_capacity ~signature_kind) small_positive_int)
        ~sexp_of:
          [%sexp_of:
            (Ledger.init_state * User_command.Valid.t list * int option list)
            * int]
        ~trials:10
        ~f:(fun ((ledger_init_state, cmds, iters), global_slot) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let%map checked =
                iter_cmds_acc cmds iters false
                  (fun _cmds_left _count_opt cmds_this_iter checked ->
                    let scan_state = Sl.scan_state !sl in
                    let work =
                      Sl.Scan_state.work_statements_for_new_diff scan_state
                    in
                    let partitions =
                      Sl.Scan_state.partition_if_overflowing scan_state
                    in
                    let fee = Fee.zero in
                    let prover = snark_worker_pk in
                    let work_done =
                      List.map
                        ~f:(fun stmts ->
                          Transaction_snark_work.Checked.create_unsafe
                            { fee; proofs = proofs ~fee ~prover stmts; prover }
                          )
                        work
                    in
                    let cmds_this_iter = cmds_this_iter |> Sequence.to_list in
                    let global_slot =
                      Mina_numbers.Global_slot_since_genesis.of_int global_slot
                    in
                    let diff, spans_partitions =
                      create_diff_spanning_partitions ~ledger:(Sl.ledger !sl)
                        ~coinbase_amount:constraint_constants.coinbase_amount
                        ~global_slot cmds_this_iter work_done partitions
                    in
                    let current_state, current_view =
                      dummy_state_and_view ~global_slot ()
                    in
                    let state_hashes =
                      Mina_state.Protocol_state.hashes current_state
                    in
                    let%bind apply_res =
                      Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                        ~constraint_constants ~global_slot !sl diff ~logger
                        ~verifier ~get_completed_work:(Fn.const None)
                        ~current_state_view:current_view
                        ~state_and_body_hash:
                          ( state_hashes.state_hash
                          , state_hashes.state_body_hash |> Option.value_exn )
                        ~coinbase_receiver ~supercharge_coinbase:true
                        ~zkapp_cmd_limit_hardcap ~signature_kind
                    in
                    match apply_res with
                    | Error err ->
                        failwith
                        @@ sprintf
                             !"Expecting the diff to be accepted, got %{sexp: \
                               Sl.Staged_ledger_error.t}"
                             err
                    | Ok
                        ( `Ledger_proof _ledger_proof
                        , `Staged_ledger sl'
                        , `Accounts_created _
                        , `Pending_coinbase_update _
                        , `Staged_total_supply _ ) ->
                        sl := sl' ;
                        return (diff, checked || spans_partitions) )
              in
              spanned := !spanned || checked ) ) ;
      (*Note: if this fails, try increasing the number of trials to get a diff that spans both partitions*)
      assert !spanned

    let%test_unit "A coinbase in the first partition with transactions in the \
                   second is rejected" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test (gen_at_capacity ~signature_kind) ~trials:1
        ~f:(fun (ledger_init_state, cmds, _iters) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let state_for slot =
                let global_slot =
                  Mina_numbers.Global_slot_since_genesis.of_int slot
                in
                let current_state, current_view =
                  dummy_state_and_view ~global_slot ()
                in
                let hashes = Mina_state.Protocol_state.hashes current_state in
                ( global_slot
                , current_view
                , (hashes.state_hash, Option.value_exn hashes.state_body_hash)
                )
              in
              (* Apply single-command blocks until the next diff spans two
                 scan state trees. *)
              let rec fill slot cmds =
                if
                  Option.is_some
                    (Sl.Scan_state.partition_if_overflowing !sl.scan_state)
                      .second
                then return (slot, cmds)
                else
                  let global_slot, current_view, state_and_body_hash =
                    state_for slot
                  in
                  let%bind _proof, diff =
                    create_and_apply ~global_slot
                      ~protocol_state_view:current_view ~state_and_body_hash
                      ~signature_kind sl
                      (Sequence.of_list (List.take cmds 1))
                      stmt_to_work_random_prover
                  in
                  fill (slot + 1)
                    (List.drop cmds
                       (List.length (Staged_ledger_diff.commands diff)) )
              in
              let%bind slot, cmds = fill 1 cmds in
              let { Sl.Scan_state.Space_partition.first = slots, job_count1; _ }
                  =
                Sl.Scan_state.partition_if_overflowing !sl.scan_state
              in
              let work_done =
                List.map
                  (Sl.Scan_state.work_statements_for_new_diff !sl.scan_state)
                  ~f:(fun stmts ->
                    Transaction_snark_work.Checked.create_unsafe
                      { fee = Fee.zero
                      ; proofs =
                          proofs ~fee:Fee.zero ~prover:snark_worker_pk stmts
                      ; prover = snark_worker_pk
                      } )
              in
              let global_slot, current_view, state_and_body_hash =
                state_for slot
              in
              (* The first partition is filled by commands and the coinbase,
                 and the second still has a command of its own. *)
              let diff =
                compute_statuses ~ledger:(Sl.ledger !sl)
                  ~coinbase_amount:constraint_constants.coinbase_amount
                  ~global_slot
                  ( { completed_works = work_done
                    ; commands = List.take cmds slots
                    ; coinbase = One None
                    ; internal_command_statuses = []
                    }
                  , None )
                |> move_last_command_to_second ~first_work_count:job_count1
              in
              match%map
                Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                  ~constraint_constants ~global_slot !sl diff ~logger ~verifier
                  ~get_completed_work:(Fn.const None)
                  ~current_state_view:current_view ~state_and_body_hash
                  ~coinbase_receiver ~supercharge_coinbase:false
                  ~zkapp_cmd_limit_hardcap ~signature_kind
              with
              | Error
                  (Sl.Staged_ledger_error.Pre_diff
                    (Coinbase_error
                      "Coinbase in the first pre-diff, but there is a second" )
                    ) ->
                  ()
              | Error err ->
                  failwithf
                    !"Expected the coinbase in the first partition to be \
                      rejected, got %{sexp: Sl.Staged_ledger_error.t}"
                    err ()
              | Ok _ ->
                  failwith
                    "A diff with a coinbase in the first partition and \
                     transactions in the second was accepted" ) )

    let%test_unit "Consecutive split blocks with zkApps on both sides replay \
                   into the snarked ledger" =
      let signature_kind = Mina_signature_kind.Testnet in
      (* capacity 8. B1 = 5 zkApps + cb (6 slots). B2 = 4 zkApps + cb, split
         2 | 3. B3 = 6 zkApps + cb, split 5 | 2. Then 1-zkApp blocks until
         proofs are emitted for trees 1..3. *)
      let iters =
        [ Some 5; Some 4; Some 6 ] @ List.init 60 ~f:(fun _ -> Some 1)
      in
      let num_zkapps =
        List.fold iters ~init:0 ~f:(fun acc x -> acc + Option.value_exn x)
      in
      Quickcheck.test ~trials:1 (gen_zkapps ~num_zkapps iters)
        ~f:(fun (ledger, zkapps, iters) ->
          async_with_given_ledger ledger (fun ~snarked_ledger sl test_mask ->
              let account_ids = ledger_account_ids ledger in
              test_simple ~global_slot:1 ~signature_kind account_ids zkapps
                iters sl ~check_snarked_ledger_transition:true test_mask
                ~snarked_ledger `One_prover
                (stmt_to_work_zero_fee ~prover:snark_worker_pk) ) )

    let%test_unit "A coinbase in the first pre-diff with commands in the \
                   second is rejected within one tree" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test (gen_at_capacity ~signature_kind) ~trials:1
        ~f:(fun (ledger_init_state, cmds, _iters) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let global_slot = Mina_numbers.Global_slot_since_genesis.zero in
              let current_state, current_view =
                dummy_state_and_view ~global_slot ()
              in
              let hashes = Mina_state.Protocol_state.hashes current_state in
              let state_and_body_hash =
                (hashes.state_hash, Option.value_exn hashes.state_body_hash)
              in
              assert (
                Option.is_none
                  (Sl.Scan_state.partition_if_overflowing !sl.scan_state).second ) ;
              let diff =
                compute_statuses ~ledger:(Sl.ledger !sl)
                  ~coinbase_amount:constraint_constants.coinbase_amount
                  ~global_slot
                  ( { completed_works = []
                    ; commands = List.take cmds 2
                    ; coinbase = One None
                    ; internal_command_statuses = []
                    }
                  , None )
                |> move_last_command_to_second ~first_work_count:0
              in
              match%map
                Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                  ~constraint_constants ~global_slot !sl diff ~logger ~verifier
                  ~get_completed_work:(Fn.const None)
                  ~current_state_view:current_view ~state_and_body_hash
                  ~coinbase_receiver ~supercharge_coinbase:false
                  ~zkapp_cmd_limit_hardcap ~signature_kind
              with
              | Error
                  (Sl.Staged_ledger_error.Pre_diff
                    (Coinbase_error
                      "Coinbase in the first pre-diff, but there is a second" )
                    ) ->
                  ()
              | Error err ->
                  failwithf
                    !"Expected the coinbase in the first pre-diff to be \
                      rejected, got %{sexp: Sl.Staged_ledger_error.t}"
                    err ()
              | Ok _ ->
                  failwith
                    "A diff with a coinbase in the first pre-diff and commands \
                     in the second was accepted" ) )

    let%test_unit "A coinbase in the first pre-diff with paid work in the \
                   second is rejected" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test (gen_at_capacity_fixed_blocks ~signature_kind 0) ~trials:1
        ~f:(fun (ledger_init_state, cmds, _iters) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let global_slot = Mina_numbers.Global_slot_since_genesis.zero in
              let current_state, current_view =
                dummy_state_and_view ~global_slot ()
              in
              let hashes = Mina_state.Protocol_state.hashes current_state in
              let state_and_body_hash =
                (hashes.state_hash, Option.value_exn hashes.state_body_hash)
              in
              let rec fill cmds =
                match
                  Sl.Scan_state.work_statements_for_new_diff !sl.scan_state
                with
                | stmts :: _ ->
                    return (stmts, cmds)
                | [] ->
                    let%bind _proof, diff =
                      create_and_apply ~global_slot
                        ~protocol_state_view:current_view ~state_and_body_hash
                        ~signature_kind sl (Sequence.of_list cmds)
                        stmt_to_work_one_prover
                    in
                    fill
                      (List.drop cmds
                         (List.length (Staged_ledger_diff.commands diff)) )
              in
              let%bind stmts, cmds = fill cmds in
              let { Staged_ledger_diff.diff = first, _ } =
                compute_statuses ~ledger:(Sl.ledger !sl)
                  ~coinbase_amount:constraint_constants.coinbase_amount
                  ~global_slot
                  ( { completed_works =
                        Option.to_list (stmt_to_work_one_prover stmts)
                    ; commands = List.take cmds 1
                    ; coinbase = One None
                    ; internal_command_statuses = []
                    }
                  , None )
              in
              let diff =
                { Staged_ledger_diff.diff =
                    ( { first with
                        completed_works = []
                      ; internal_command_statuses = [ Applied ]
                      }
                    , Some
                        { completed_works = first.completed_works
                        ; commands = []
                        ; coinbase = Zero
                        ; internal_command_statuses = [ Applied ]
                        } )
                }
              in
              match%map
                Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                  ~constraint_constants ~global_slot !sl diff ~logger ~verifier
                  ~get_completed_work:(Fn.const None)
                  ~current_state_view:current_view ~state_and_body_hash
                  ~coinbase_receiver ~supercharge_coinbase:false
                  ~zkapp_cmd_limit_hardcap ~signature_kind
              with
              | Error (Sl.Staged_ledger_error.Pre_diff (Coinbase_error _)) ->
                  ()
              | Error err ->
                  failwithf
                    !"Expected the coinbase in the first pre-diff to be \
                      rejected, got %{sexp: Sl.Staged_ledger_error.t}"
                    err ()
              | Ok _ ->
                  failwith
                    "A diff with a coinbase in the first pre-diff and paid \
                     work in the second was accepted" ) )

    let%test_unit "A diff that splits its coinbase is rejected" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test (gen_at_capacity ~signature_kind) ~trials:1
        ~f:(fun (ledger_init_state, _cmds, _iters) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let global_slot = Mina_numbers.Global_slot_since_genesis.zero in
              let current_state, current_view =
                dummy_state_and_view ~global_slot ()
              in
              let state_hashes =
                Mina_state.Protocol_state.hashes current_state
              in
              let diff =
                Staged_ledger_diff.forget
                  { diff =
                      ( { completed_works = []
                        ; commands = []
                        ; coinbase = Two None
                        ; internal_command_statuses =
                            [ Transaction_status.Applied; Applied ]
                        }
                      , None )
                  }
              in
              match%map
                Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                  ~constraint_constants ~global_slot !sl diff ~logger ~verifier
                  ~get_completed_work:(Fn.const None)
                  ~current_state_view:current_view
                  ~state_and_body_hash:
                    ( state_hashes.state_hash
                    , state_hashes.state_body_hash |> Option.value_exn )
                  ~coinbase_receiver ~supercharge_coinbase:false
                  ~zkapp_cmd_limit_hardcap ~signature_kind
              with
              | Error
                  (Sl.Staged_ledger_error.Pre_diff
                    (Pre_diff_info.Error.Coinbase_error _) ) ->
                  ()
              | Error err ->
                  failwithf
                    !"Expected a coinbase error, got %{sexp: \
                      Sl.Staged_ledger_error.t}"
                    err ()
              | Ok _ ->
                  failwith "A diff that splits its coinbase was accepted" ) )

    let%test_unit "A diff with commands and no coinbase is rejected" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test (gen_at_capacity ~signature_kind) ~trials:1
        ~f:(fun (ledger_init_state, cmds, _iters) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let global_slot = Mina_numbers.Global_slot_since_genesis.zero in
              let current_state, current_view =
                dummy_state_and_view ~global_slot ()
              in
              let state_hashes =
                Mina_state.Protocol_state.hashes current_state
              in
              let diff =
                Staged_ledger_diff.forget
                  { diff =
                      ( { completed_works = []
                        ; commands =
                            [ { With_status.data = List.hd_exn cmds
                              ; status = Transaction_status.Applied
                              }
                            ]
                        ; coinbase = Zero
                        ; internal_command_statuses = [ Applied ]
                        }
                      , None )
                  }
              in
              match%map
                Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                  ~constraint_constants ~global_slot !sl diff ~logger ~verifier
                  ~get_completed_work:(Fn.const None)
                  ~current_state_view:current_view
                  ~state_and_body_hash:
                    ( state_hashes.state_hash
                    , state_hashes.state_body_hash |> Option.value_exn )
                  ~coinbase_receiver ~supercharge_coinbase:false
                  ~zkapp_cmd_limit_hardcap ~signature_kind
              with
              | Error
                  (Sl.Staged_ledger_error.Pre_diff
                    (Pre_diff_info.Error.Coinbase_error _) ) ->
                  ()
              | Error err ->
                  failwithf
                    !"Expected a coinbase error, got %{sexp: \
                      Sl.Staged_ledger_error.t}"
                    err ()
              | Ok _ ->
                  failwith "A diff with commands and no coinbase was accepted" ) )

    let%test_unit "Provers can't pay the account creation fee" =
      let signature_kind = Mina_signature_kind.Testnet in
      let no_work_included (diff : Staged_ledger_diff.t) =
        List.is_empty (Staged_ledger_diff.completed_works diff)
      in
      let stmt_to_work stmts =
        let prover = stmt_to_prover stmts in
        let fee =
          Currency.Fee.(sub work_fee (of_nanomina_int_exn 1))
          |> Option.value_exn
        in
        Some
          (Transaction_snark_work.Checked.create_unsafe
             { fee; proofs = proofs ~fee ~prover stmts; prover } )
      in
      Quickcheck.test
        Quickcheck.Generator.(
          tuple2 (gen_below_capacity ~signature_kind ()) small_positive_int)
        ~sexp_of:
          [%sexp_of:
            (Ledger.init_state * User_command.Valid.t list * int option list)
            * int]
        ~shrinker:
          (Quickcheck.Shrinker.create
             (fun ((init_state, cmds, iters), global_slot) ->
               if List.length iters > 1 then
                 Sequence.singleton
                   ( ( init_state
                     , List.take cmds (List.length cmds - transaction_capacity)
                     , [ None ] )
                   , global_slot )
               else Sequence.empty ) )
        ~trials:1
        ~f:(fun ((ledger_init_state, cmds, iters), global_slot) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              iter_cmds_acc cmds iters ()
                (fun _cmds_left _count_opt cmds_this_iter () ->
                  let diff =
                    let global_slot =
                      Mina_numbers.Global_slot_since_genesis.of_int global_slot
                    in
                    let current_state_view = dummy_state_view ~global_slot () in
                    let diff_result =
                      Sl.create_diff ~constraint_constants ~global_slot !sl
                        ~logger ~current_state_view
                        ~transactions_by_fee:cmds_this_iter
                        ~get_completed_work:stmt_to_work ~coinbase_receiver
                        ~supercharge_coinbase:true ~zkapp_cmd_limit:None
                    in
                    match diff_result with
                    | Ok (diff, _invalid_txns) ->
                        Staged_ledger_diff.forget diff
                    | Error e ->
                        Error.raise (Pre_diff_info.Error.to_error e)
                  in
                  (*No proofs were purchased since the fee for the proofs are not sufficient to pay for account creation*)
                  assert (no_work_included diff) ;
                  Deferred.return (diff, ()) ) ) )

    let stmt_to_work_restricted work_list provers
        (stmts : Transaction_snark_work.Statement.t) :
        Transaction_snark_work.Checked.t option =
      let prover =
        match provers with
        | `Many_provers ->
            stmt_to_prover stmts
        | `One_prover ->
            snark_worker_pk
      in
      if
        Option.is_some
          (List.find work_list ~f:(fun s ->
               Transaction_snark_work.Statement.compare s stmts = 0 ) )
      then
        let fee = work_fee in
        Some
          (Transaction_snark_work.Checked.create_unsafe
             { fee; proofs = proofs ~fee ~prover stmts; prover } )
      else None

    (** Like test_simple but with a random number of completed jobs available.
                   *)

    let test_random_number_of_proofs :
           global_slot:int
        -> signature_kind:Mina_signature_kind.t
        -> Ledger.init_state
        -> User_command.Valid.t list
        -> int option list
        -> int list
        -> Sl.t ref
        -> Ledger.Mask.Attached.t
        -> [ `One_prover | `Many_provers ]
        -> unit Deferred.t =
     fun ~global_slot ~signature_kind init_state cmds cmd_iters proofs_available
         sl test_mask provers ->
      let%map proofs_available_left =
        iter_cmds_acc cmds cmd_iters proofs_available
          (fun cmds_left _count_opt cmds_this_iter proofs_available_left ->
            let work_list : Transaction_snark_work.Statement.t list =
              Transaction_snark_scan_state.all_work_statements_exn
                !sl.scan_state
            in
            let proofs_available_this_iter =
              List.hd_exn proofs_available_left
            in
            let global_slot =
              Mina_numbers.Global_slot_since_genesis.of_int global_slot
            in
            let current_state, current_state_view =
              dummy_state_and_view ~global_slot ()
            in
            let state_and_body_hash =
              let state_hashes =
                Mina_state.Protocol_state.hashes current_state
              in
              ( state_hashes.state_hash
              , state_hashes.state_body_hash |> Option.value_exn )
            in
            let%map _proof, diff =
              create_and_apply ~global_slot ~state_and_body_hash
                ~protocol_state_view:current_state_view ~signature_kind sl
                cmds_this_iter
                (stmt_to_work_restricted
                   (List.take work_list proofs_available_this_iter)
                   provers )
            in
            let cmds_applied_this_iter =
              List.length @@ Staged_ledger_diff.commands diff
            in
            let cb = coinbase_count diff in
            assert (proofs_available_this_iter = 0 || cb > 0) ;
            ( match provers with
            | `One_prover ->
                assert (cb <= 1)
            | `Many_provers ->
                assert (cb <= 2) ) ;
            let coinbase_cost = coinbase_cost diff in
            assert_ledger test_mask ~coinbase_cost ~global_slot
              ~protocol_state_view:current_state_view ~signature_kind !sl
              cmds_left cmds_applied_this_iter (init_pks init_state) ;
            (diff, List.tl_exn proofs_available_left) )
      in
      assert (List.is_empty proofs_available_left)

    let%test_unit "max throughput-random number of proofs-worst case provers" =
      let signature_kind = Mina_signature_kind.Testnet in
      (* Always at worst case number of provers *)
      let g =
        let open Quickcheck.Generator.Let_syntax in
        let%bind ledger_init_state, cmds, iters =
          gen_at_capacity ~signature_kind
        in
        (* How many proofs will be available at each iteration. *)
        let%bind proofs_available =
          (* I think in the worst case every user command begets 1.5
             transactions - one for the command and half of one for a fee
             transfer - and the merge overhead means you need (amortized) twice
             as many SNARKs as transactions, but since a SNARK work usually
             covers two SNARKS it cancels. So we need to admit up to (1.5 * the
             number of commands) works. I make it twice as many for simplicity
             and to cover coinbases. *)
          Quickcheck_lib.map_gens iters ~f:(fun _ ->
              Int.gen_incl 0 (transaction_capacity * 2) )
        in
        let%map global_slot = Quickcheck.Generator.small_positive_int in
        (ledger_init_state, cmds, iters, proofs_available, global_slot)
      in
      Quickcheck.test g ~trials:10
        ~f:(fun (ledger_init_state, cmds, iters, proofs_available, global_slot)
           ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl test_mask ->
              test_random_number_of_proofs ~global_slot ~signature_kind
                ledger_init_state cmds iters proofs_available sl test_mask
                `Many_provers ) )

    let%test_unit "random no of transactions-random number of proofs-worst \
                   case provers" =
      let signature_kind = Mina_signature_kind.Testnet in
      let g =
        let open Quickcheck.Generator.Let_syntax in
        let%bind ledger_init_state, cmds, iters =
          gen_below_capacity ~signature_kind ~extra_blocks:true ()
        in
        let%bind proofs_available =
          Quickcheck_lib.map_gens iters ~f:(fun cmds_opt ->
              Int.gen_incl 0 (3 * Option.value_exn cmds_opt) )
        in
        let%map global_slot = Quickcheck.Generator.small_positive_int in
        (ledger_init_state, cmds, iters, proofs_available, global_slot)
      in
      let shrinker =
        Quickcheck.Shrinker.create
          (fun (ledger_init_state, cmds, iters, proofs_available, global_slot)
          ->
            let all_but_last xs = List.take xs (List.length xs - 1) in
            let iter_count = List.length iters in
            let mod_iters iters' =
              ( ledger_init_state
              , List.take cmds
                @@ List.sum (module Int) iters' ~f:(Option.value ~default:0)
              , iters'
              , List.take proofs_available (List.length iters')
              , global_slot )
            in
            let half_iters =
              if iter_count > 1 then
                Some (mod_iters (List.take iters (iter_count / 2)))
              else None
            in
            let one_less_iters =
              if iter_count > 2 then Some (mod_iters (all_but_last iters))
              else None
            in
            List.filter_map [ half_iters; one_less_iters ] ~f:Fn.id
            |> Sequence.of_list )
      in
      Quickcheck.test g ~shrinker ~shrink_attempts:`Exhaustive
        ~sexp_of:
          [%sexp_of:
            Ledger.init_state
            * User_command.Valid.t list
            * int option list
            * int list
            * int] ~trials:5
        ~f:(fun (ledger_init_state, cmds, iters, proofs_available, global_slot)
           ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl test_mask ->
              test_random_number_of_proofs ~global_slot ~signature_kind
                ledger_init_state cmds iters proofs_available sl test_mask
                `Many_provers ) )

    let%test_unit "Random number of commands-random number of proofs-one \
                   prover)" =
      let signature_kind = Mina_signature_kind.Testnet in
      let g =
        let open Quickcheck.Generator.Let_syntax in
        let%bind ledger_init_state, cmds, iters =
          gen_below_capacity ~signature_kind ~extra_blocks:true ()
        in
        let%bind proofs_available =
          Quickcheck_lib.map_gens iters ~f:(fun cmds_opt ->
              Int.gen_incl 0 (3 * Option.value_exn cmds_opt) )
        in
        let%map global_slot = Quickcheck.Generator.small_positive_int in
        (ledger_init_state, cmds, iters, proofs_available, global_slot)
      in
      Quickcheck.test g ~trials:10
        ~f:(fun (ledger_init_state, cmds, iters, proofs_available, global_slot)
           ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl test_mask ->
              test_random_number_of_proofs ~global_slot ~signature_kind
                ledger_init_state cmds iters proofs_available sl test_mask
                `One_prover ) )

    let stmt_to_work_random_fee work_list provers
        (stmts : Transaction_snark_work.Statement.t) :
        Transaction_snark_work.Checked.t option =
      let prover =
        match provers with
        | `Many_provers ->
            stmt_to_prover stmts
        | `One_prover ->
            snark_worker_pk
      in
      Option.map
        (List.find work_list ~f:(fun (s, _) ->
             Transaction_snark_work.Statement.compare s stmts = 0 ) )
        ~f:(fun (_, fee) ->
          Transaction_snark_work.Checked.create_unsafe
            { fee; proofs = proofs ~fee ~prover stmts; prover } )

    (** Like test_random_number_of_proofs but with random proof fees.
                   *)
    let test_random_proof_fee :
           global_slot:int
        -> signature_kind:Mina_signature_kind.t
        -> Ledger.init_state
        -> User_command.Valid.t list
        -> int option list
        -> (int * Fee.t list) list
        -> Sl.t ref
        -> Ledger.Mask.Attached.t
        -> [ `One_prover | `Many_provers ]
        -> unit Deferred.t =
     fun ~global_slot ~signature_kind _init_state cmds cmd_iters
         proofs_available sl _test_mask provers ->
      let%map proofs_available_left =
        iter_cmds_acc cmds cmd_iters proofs_available
          (fun _cmds_left _count_opt cmds_this_iter proofs_available_left ->
            let work_list : Transaction_snark_work.Statement.t list =
              Sl.Scan_state.work_statements_for_new_diff (Sl.scan_state !sl)
            in
            let proofs_available_this_iter, fees_for_each =
              List.hd_exn proofs_available_left
            in
            let work_to_be_done =
              let work_list = List.take work_list proofs_available_this_iter in
              List.(zip_exn work_list (take fees_for_each (length work_list)))
            in
            let global_slot =
              Mina_numbers.Global_slot_since_genesis.of_int global_slot
            in
            let current_state, current_state_view =
              dummy_state_and_view ~global_slot ()
            in
            let state_and_body_hash =
              let state_hashes =
                Mina_state.Protocol_state.hashes current_state
              in
              ( state_hashes.state_hash
              , state_hashes.state_body_hash |> Option.value_exn )
            in
            let%map _proof, diff =
              create_and_apply ~global_slot
                ~protocol_state_view:current_state_view ~state_and_body_hash
                ~signature_kind sl cmds_this_iter
                (stmt_to_work_random_fee work_to_be_done provers)
            in
            let sorted_work_from_diff1
                (pre_diff :
                  Staged_ledger_diff.Pre_diff_with_at_most_two_coinbase.t ) =
              List.sort pre_diff.completed_works ~compare:(fun w w' ->
                  Fee.compare w.fee w'.fee )
            in
            let sorted_work_from_diff2
                (pre_diff :
                  Staged_ledger_diff.Pre_diff_with_at_most_one_coinbase.t option
                  ) =
              Option.value_map pre_diff ~default:[] ~f:(fun p ->
                  List.sort p.completed_works ~compare:(fun w w' ->
                      Fee.compare w.fee w'.fee ) )
            in
            let () =
              let assert_same_fee { Coinbase.Fee_transfer.fee; _ } fee' =
                assert (Fee.equal fee fee')
              in
              let first_pre_diff, second_pre_diff_opt = diff.diff in
              match
                ( first_pre_diff.coinbase
                , Option.value_map second_pre_diff_opt
                    ~default:Staged_ledger_diff.At_most_one.Zero ~f:(fun d ->
                      d.coinbase ) )
              with
              | ( Staged_ledger_diff.At_most_two.Zero
                , Staged_ledger_diff.At_most_one.Zero )
              | Two None, Zero ->
                  ()
              | One ft_opt, Zero ->
                  Option.value_map ft_opt ~default:() ~f:(fun single ->
                      let work =
                        List.hd_exn (sorted_work_from_diff1 first_pre_diff)
                      in
                      assert_same_fee single work.fee )
              | Zero, One ft_opt ->
                  Option.value_map ft_opt ~default:() ~f:(fun single ->
                      let work =
                        List.hd_exn (sorted_work_from_diff2 second_pre_diff_opt)
                      in
                      assert_same_fee single work.fee )
              | Two (Some (ft, ft_opt)), Zero ->
                  let work_done = sorted_work_from_diff1 first_pre_diff in
                  let work = List.hd_exn work_done in
                  assert_same_fee ft work.fee ;
                  Option.value_map ft_opt ~default:() ~f:(fun single ->
                      let work = List.hd_exn (List.drop work_done 1) in
                      assert_same_fee single work.fee )
              | _ ->
                  failwith @@ "Incorrect coinbase in the diff "
                  ^ ( Staged_ledger_diff.read_all_proofs_from_disk diff
                    |> Staged_ledger_diff.Stable.Latest.to_yojson
                    |> Yojson.Safe.to_string )
            in
            (diff, List.tl_exn proofs_available_left) )
      in
      assert (List.is_empty proofs_available_left)

    let%test_unit "max throughput-random-random fee-number of proofs-worst \
                   case provers" =
      (* Always at worst case number of provers *)
      let signature_kind = Mina_signature_kind.Testnet in
      let g =
        let open Quickcheck.Generator.Let_syntax in
        let%bind ledger_init_state, cmds, iters =
          gen_at_capacity ~signature_kind
        in
        (* How many proofs will be available at each iteration. *)
        let%bind proofs_available =
          Quickcheck_lib.map_gens iters ~f:(fun _ ->
              let%bind number_of_proofs =
                Int.gen_incl 0 (transaction_capacity * 2)
              in
              let%map fees =
                Quickcheck.Generator.list_with_length number_of_proofs
                  Fee.(
                    gen_incl (of_nanomina_int_exn 1) (of_nanomina_int_exn 20))
              in
              (number_of_proofs, fees) )
        in
        let%map global_slot = Quickcheck.Generator.small_positive_int in
        (ledger_init_state, cmds, iters, proofs_available, global_slot)
      in
      Quickcheck.test g ~trials:10
        ~f:(fun (ledger_init_state, cmds, iters, proofs_available, global_slot)
           ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl test_mask ->
              test_random_proof_fee ~global_slot ~signature_kind
                ledger_init_state cmds iters proofs_available sl test_mask
                `Many_provers ) )

    let%test_unit "Max throughput-random fee" =
      let signature_kind = Mina_signature_kind.Testnet in
      let g =
        let open Quickcheck.Generator.Let_syntax in
        let%bind ledger_init_state, cmds, iters =
          gen_at_capacity ~signature_kind
        in
        let%bind proofs_available =
          Quickcheck_lib.map_gens iters ~f:(fun _ ->
              let number_of_proofs =
                transaction_capacity
                (*All proofs are available*)
              in
              let%map fees =
                Quickcheck.Generator.list_with_length number_of_proofs
                  Fee.(
                    gen_incl (of_nanomina_int_exn 1) (of_nanomina_int_exn 20))
              in
              (number_of_proofs, fees) )
        in
        let%map global_slot = Quickcheck.Generator.small_positive_int in
        (ledger_init_state, cmds, iters, proofs_available, global_slot)
      in
      Quickcheck.test g
        ~sexp_of:
          [%sexp_of:
            Ledger.init_state
            * Mina_base.User_command.Valid.t list
            * int option list
            * (int * Fee.t list) list
            * int] ~trials:10
        ~f:(fun (ledger_init_state, cmds, iters, proofs_available, global_slot)
           ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl test_mask ->
              test_random_proof_fee ~global_slot ~signature_kind
                ledger_init_state cmds iters proofs_available sl test_mask
                `Many_provers ) )

    let%test_unit "Work fees near the transaction fees in a diff that spans \
                   two trees" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test Ledger.gen_initial_ledger_state ~trials:1
        ~f:(fun ledger_init_state ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let global_slot = Mina_numbers.Global_slot_since_genesis.zero in
              let current_state, protocol_state_view =
                dummy_state_and_view ~global_slot ()
              in
              let hashes = Mina_state.Protocol_state.hashes current_state in
              let state_and_body_hash =
                (hashes.state_hash, Option.value_exn hashes.state_body_hash)
              in
              let sender, _, _, _ = ledger_init_state.(0) in
              let sender_pk = Public_key.compress sender.public_key in
              let payments ledger fees =
                let { Account.nonce; _ } =
                  Ledger.location_of_account ledger
                    (Account_id.create sender_pk Token_id.default)
                  |> Option.bind ~f:(Ledger.get ledger)
                  |> Option.value_exn
                in
                List.folding_map fees ~init:nonce ~f:(fun nonce fee ->
                    let payload =
                      Signed_command.Payload.create ~fee ~fee_payer_pk:sender_pk
                        ~nonce ~valid_until:None ~memo:Signed_command_memo.dummy
                        ~body:
                          (Payment
                             { receiver_pk = sender_pk
                             ; amount = Currency.Amount.of_mina_int_exn 1
                             } )
                    in
                    ( Mina_numbers.Account_nonce.succ nonce
                    , User_command.Signed_command
                        (Signed_command.sign ~signature_kind sender payload) ) )
              in
              let apply_block sl ~fees ~work_fees =
                let work, _ =
                  List.zip_with_remainder
                    (Sl.Scan_state.work_statements_for_new_diff !sl.scan_state)
                    work_fees
                in
                let%map _proof, diff =
                  create_and_apply ~global_slot ~protocol_state_view
                    ~state_and_body_hash ~signature_kind sl
                    (Sequence.of_list (payments (Sl.ledger !sl) fees))
                    (stmt_to_work_random_fee work `One_prover)
                in
                assert (coinbase_count diff = 1)
              in
              let equal_fees count fee = List.init count ~f:(Fn.const fee) in
              let%bind () =
                Deferred.List.iter
                  (List.range 0 (max_blocks_for_coverage 0))
                  ~f:(fun _ ->
                    apply_block sl
                      ~fees:
                        (equal_fees transaction_capacity (Fee.of_mina_int_exn 1))
                      ~work_fees:(equal_fees transaction_capacity Fee.zero) )
              in
              let fees =
                List.map ~f:Fee.of_mina_string_exn
                  [ "9.75"; "9.62"; "8"; "7.69"; "6.68"; "6" ]
              in
              Deferred.List.iter
                (List.range 0 (transaction_capacity - 1))
                ~f:(fun command_count ->
                  let sl = ref !sl in
                  (* Only the work this block needs, so that the rest is left
                     for the diffs below. *)
                  let%bind () =
                    apply_block sl
                      ~fees:(equal_fees command_count (Fee.of_mina_int_exn 1))
                      ~work_fees:(equal_fees (command_count + 1) Fee.zero)
                  in
                  let { Sl.Scan_state.Space_partition.first = _, first_work
                      ; second
                      } =
                    Sl.Scan_state.partition_if_overflowing !sl.scan_state
                  in
                  let _, second_work = Option.value_exn second in
                  Deferred.List.iter (List.range 60 90) ~f:(fun tenths ->
                      let work_fee =
                        Fee.of_nanomina_int_exn (tenths * 100_000_000)
                      in
                      (* Work for the second tree is free, so that only the
                         first is short of fees. *)
                      apply_block (ref !sl) ~fees
                        ~work_fees:
                          ( equal_fees first_work work_fee
                          @ equal_fees second_work Fee.zero ) ) ) ) )

    (* A block producer that also sells snark work can buy its own work in its
       block. When that work is the cheapest, the coinbase pays for it, and
       [Coinbase.create] drops a fee transfer to the coinbase's own receiver.
       The fee remainder must still be what the commands paid less what the
       other provers are paid, so that the block mints only the coinbase. *)
    let%test_unit "The coinbase receiver's own work bought through the \
                   coinbase alongside other provers' work" =
      let signature_kind = Mina_signature_kind.Testnet in
      Quickcheck.test Ledger.gen_initial_ledger_state ~trials:1
        ~f:(fun ledger_init_state ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let global_slot = Mina_numbers.Global_slot_since_genesis.zero in
              let current_state, protocol_state_view =
                dummy_state_and_view ~global_slot ()
              in
              let hashes = Mina_state.Protocol_state.hashes current_state in
              let state_and_body_hash =
                (hashes.state_hash, Option.value_exn hashes.state_body_hash)
              in
              let sender, _, _, _ = ledger_init_state.(0) in
              let sender_pk = Public_key.compress sender.public_key in
              let get_account ledger pk =
                Ledger.location_of_account ledger
                  (Account_id.create pk Token_id.default)
                |> Option.bind ~f:(Ledger.get ledger)
              in
              (* Payments from the sender to itself, so that only their fees
                 move currency. *)
              let payments ledger fees =
                let { Account.nonce; _ } =
                  Option.value_exn (get_account ledger sender_pk)
                in
                List.folding_map fees ~init:nonce ~f:(fun nonce fee ->
                    let payload =
                      Signed_command.Payload.create ~fee ~fee_payer_pk:sender_pk
                        ~nonce ~valid_until:None ~memo:Signed_command_memo.dummy
                        ~body:
                          (Payment
                             { receiver_pk = sender_pk
                             ; amount = Currency.Amount.of_mina_int_exn 1
                             } )
                    in
                    ( Mina_numbers.Account_nonce.succ nonce
                    , User_command.Signed_command
                        (Signed_command.sign ~signature_kind sender payload) ) )
              in
              let work_by ~prover ~fee stmts =
                Some
                  (Transaction_snark_work.Checked.create_unsafe
                     { fee; proofs = proofs ~fee ~prover stmts; prover } )
              in
              let equal_fees count fee = List.init count ~f:(Fn.const fee) in
              (* Blocks with free work, until a diff has work to buy. *)
              let%bind () =
                Deferred.List.iter
                  (List.range 0 (max_blocks_for_coverage 0))
                  ~f:(fun _ ->
                    let%map _ =
                      create_and_apply ~global_slot ~protocol_state_view
                        ~state_and_body_hash ~signature_kind sl
                        (Sequence.of_list
                           (payments (Sl.ledger !sl)
                              (equal_fees transaction_capacity
                                 (Fee.of_mina_int_exn 1) ) ) )
                        (stmt_to_work_zero_fee ~prover:snark_worker_pk)
                    in
                    () )
              in
              (* The coinbase receiver sells one piece of work for less than
                 everyone else, so the coinbase pays for it. *)
              let receiver_work =
                List.hd_exn
                  (Sl.Scan_state.work_statements_for_new_diff !sl.scan_state)
              in
              let stmt_to_work stmts =
                if Transaction_snark_work.Statement.equal stmts receiver_work
                then
                  work_by ~prover:coinbase_receiver ~fee:(Fee.of_mina_int_exn 1)
                    stmts
                else
                  work_by ~prover:snark_worker_pk ~fee:(Fee.of_mina_int_exn 2)
                    stmts
              in
              let total_balance ledger =
                List.fold (Ledger.to_list_sequential ledger)
                  ~init:Currency.Amount.zero ~f:(fun total account ->
                    Currency.Amount.(
                      add total (Currency.Balance.to_amount account.balance))
                    |> Option.value_exn )
              in
              let receiver_balance ledger =
                (Option.value_exn (get_account ledger coinbase_receiver))
                  .balance
              in
              let ledger_before = Sl.ledger !sl in
              let total_before = total_balance ledger_before in
              let receiver_before = receiver_balance ledger_before in
              let accounts_before = Ledger.num_accounts ledger_before in
              let%map ( _proof
                      , diff
                      , _advance
                      , _pc_update
                      , supercharge_coinbase
                      , _staged_total_supply ) =
                create_and_apply_with_state_body_hash
                  ~current_state_view:protocol_state_view ~global_slot
                  ~state_and_body_hash ~signature_kind sl
                  (Sequence.of_list
                     (payments ledger_before
                        (equal_fees transaction_capacity
                           (Fee.of_mina_int_exn 10) ) ) )
                  stmt_to_work
              in
              let sum_fees fees =
                List.fold fees ~init:Fee.zero ~f:(fun total fee ->
                    Option.value_exn (Fee.add total fee) )
              in
              (* The case under test: the coinbase pays the receiver for its
                 own work, and another prover's work is in the block too. *)
              assert (
                List.exists
                  (coinbase_first_prediff (fst diff.diff).coinbase |> snd)
                  ~f:(fun ft ->
                    Public_key.Compressed.equal ft.receiver_pk coinbase_receiver
                    ) ) ;
              let other_provers_fees =
                Staged_ledger_diff.completed_works diff
                |> List.filter_map ~f:(fun (work : Transaction_snark_work.t) ->
                       Option.some_if
                         (not
                            (Public_key.Compressed.equal work.prover
                               coinbase_receiver ) )
                         work.fee )
                |> sum_fees
              in
              assert (Fee.(other_provers_fees > zero)) ;
              let command_fees =
                Staged_ledger_diff.commands diff
                |> List.map ~f:(fun cmd ->
                       User_command.fee cmd.With_status.data )
                |> sum_fees
              in
              let coinbase_amount =
                if supercharge_coinbase then
                  Option.value_exn
                    (Currency.Amount.scale constraint_constants.coinbase_amount
                       constraint_constants.supercharged_coinbase_factor )
                else constraint_constants.coinbase_amount
              in
              let fee_remainder =
                Option.value_exn (Fee.sub command_fees other_provers_fees)
              in
              let ledger_after = Sl.ledger !sl in
              (* The receiver gets the coinbase and the fee remainder, which
                 includes what it charged for its own work. *)
              let expected_receiver_balance =
                let open Currency.Balance in
                let with_coinbase =
                  Option.value_exn (receiver_before + coinbase_amount)
                in
                Option.value_exn
                  (with_coinbase + Currency.Amount.of_fee fee_remainder)
              in
              [%test_eq: Currency.Balance.t]
                (receiver_balance ledger_after)
                expected_receiver_balance ;
              (* Fees only move currency, so the block mints the coinbase, less
                 the fees of the accounts it creates. *)
              let accounts_created =
                Ledger.num_accounts ledger_after - accounts_before
              in
              let expected_total_balance =
                let open Currency.Amount in
                let creation_fees =
                  Option.value_exn
                    (scale
                       (of_fee constraint_constants.account_creation_fee)
                       accounts_created )
                in
                let minted =
                  Option.value_exn (coinbase_amount - creation_fees)
                in
                Option.value_exn (total_before + minted)
              in
              [%test_eq: Currency.Amount.t]
                (total_balance ledger_after)
                expected_total_balance ) )

    let%test_unit "Discarding the coinbase receiver's own work doesn't free up \
                   any budget" =
      let fee = Fee.of_mina_int_exn 1 in
      let provers = [ snark_worker_pk; coinbase_receiver; coinbase_receiver ] in
      let stmts =
        Quickcheck.random_value
          (Quickcheck.Generator.list_with_length (List.length provers)
             Transaction_snark_work.Statement.gen )
      in
      let work_by prover stmts =
        Transaction_snark_work.Checked.create_unsafe
          { fee; proofs = proofs ~fee ~prover stmts; prover }
      in
      (* There is only room for the work of the first partition, so some is
         discarded. With no commands, only the coinbase can pay for work. *)
      let resources, _log =
        one_prediff ~constraint_constants
          (Sequence.of_list (List.map2_exn provers stmts ~f:work_by))
          Sequence.empty ~receiver:coinbase_receiver
          { first = (1, 1); second = Some (7, 6) }
          ~is_coinbase_receiver_new:false ~supercharge_coinbase:false
      in
      ignore (Or_error.ok_exn (Resources.rebudget resources) : Fee.t)

    let check_pending_coinbase ~supercharge_coinbase
        ~(block : Pending_coinbase.Block_commitment.t) proof ~sl_before
        ~sl_after (_state_hash, state_body_hash) global_slot pc_update =
      let pending_coinbase_before = Sl.pending_coinbase_collection sl_before in
      let pending_coinbase_after = Sl.pending_coinbase_collection sl_after in
      let root_before = Pending_coinbase.merkle_root pending_coinbase_before in
      let unchecked_root_after =
        Pending_coinbase.merkle_root pending_coinbase_after
      in
      let current =
        Mina_numbers.Index.Checked.constant
          (Pending_coinbase.current_index pending_coinbase_before)
      in
      let next =
        Mina_numbers.Index.Checked.constant
          (Pending_coinbase.current_index pending_coinbase_after)
      in
      let f_pop_and_add () =
        let open Snark_params.Tick in
        let open Pending_coinbase in
        let proof_emitted =
          if Option.is_some proof then Boolean.true_ else Boolean.false_
        in
        let%bind root_after_popping, _deleted_stack =
          Pending_coinbase.Checked.pop_coinbases ~constraint_constants ~current
            ~proof_emitted
            (Hash.var_of_t root_before)
        in
        let pc_update_var = Update.var_of_t pc_update in
        let coinbase_receiver =
          Public_key.Compressed.(var_of_t coinbase_receiver)
        in
        let supercharge_coinbase = Boolean.var_of_value supercharge_coinbase in
        let state_body_hash_var = State_body_hash.var_of_t state_body_hash in
        let global_slot_var =
          Mina_numbers.Global_slot_since_genesis.Checked.constant global_slot
        in
        Pending_coinbase.Checked.add_coinbase ~constraint_constants
          root_after_popping pc_update_var ~coinbase_receiver
          ~supercharge_coinbase ~current ~next
          ~block:
            { height = Mina_numbers.Length.Checked.constant block.height
            ; staged_ledger_hash =
                Snark_params.Tick.Field.Var.constant block.staged_ledger_hash
            ; total_supply = Currency.Amount.var_of_t block.total_supply
            }
          state_body_hash_var global_slot_var
      in
      let checked_root_after_update =
        let open Snark_params.Tick in
        let open Pending_coinbase in
        let comp =
          let%map result =
            handle f_pop_and_add (unstage (handler pending_coinbase_before))
          in
          As_prover.read Hash.typ result
        in
        let x = Or_error.ok_exn (run_and_check comp) in
        x
      in
      [%test_eq: Pending_coinbase.Hash.t] unchecked_root_after
        checked_root_after_update

    let test_pending_coinbase :
           global_slot:int
        -> signature_kind:Mina_signature_kind.t
        -> Ledger.init_state
        -> User_command.Valid.t list
        -> int option list
        -> int list
        -> Sl.t ref
        -> Ledger.Mask.Attached.t
        -> [ `One_prover | `Many_provers ]
        -> unit Deferred.t =
     fun ~global_slot ~signature_kind init_state cmds cmd_iters proofs_available
         sl test_mask provers ->
      let global_slot =
        Mina_numbers.Global_slot_since_genesis.of_int global_slot
      in
      let%map proofs_available_left, _ =
        iter_cmds_acc cmds cmd_iters (proofs_available, global_slot)
          (fun
            cmds_left
            _count_opt
            cmds_this_iter
            (proofs_available_left, global_slot)
          ->
            let work_list : Transaction_snark_work.Statement.t list =
              Sl.Scan_state.all_work_statements_exn !sl.scan_state
            in
            let proofs_available_this_iter =
              List.hd_exn proofs_available_left
            in
            let sl_before = !sl in
            let current_state, current_state_view =
              dummy_state_and_view ~global_slot ()
            in
            let state_and_body_hash =
              let state_hashes =
                Mina_state.Protocol_state.hashes current_state
              in
              ( state_hashes.state_hash
              , state_hashes.state_body_hash |> Option.value_exn )
            in
            let%map ( proof
                    , diff
                    , _advance
                    , pc_update
                    , supercharge_coinbase
                    , staged_total_supply ) =
              create_and_apply_with_state_body_hash ~current_state_view
                ~global_slot ~state_and_body_hash ~signature_kind sl
                cmds_this_iter
                (stmt_to_work_restricted
                   (List.take work_list proofs_available_this_iter)
                   provers )
            in
            (*What the block's coinbase records about the block, as the
              blockchain snark would state it.*)
            let block : Pending_coinbase.Block_commitment.t =
              { height =
                  Mina_numbers.Length.succ
                    current_state_view
                      .Zkapp_precondition.Protocol_state.Poly.blockchain_length
              ; staged_ledger_hash =
                  ( Ledger.merkle_root (Sl.ledger !sl)
                    :> Snark_params.Tick.Field.t )
              ; total_supply = staged_total_supply
              }
            in
            check_pending_coinbase proof ~supercharge_coinbase ~block ~sl_before
              ~sl_after:!sl state_and_body_hash global_slot pc_update ;
            let cmds_applied_this_iter =
              List.length @@ Staged_ledger_diff.commands diff
            in
            let cb = coinbase_count diff in
            assert (proofs_available_this_iter = 0 || cb > 0) ;
            ( match provers with
            | `One_prover ->
                assert (cb <= 1)
            | `Many_provers ->
                assert (cb <= 2) ) ;
            let coinbase_cost = coinbase_cost diff in
            assert_ledger test_mask ~coinbase_cost ~global_slot
              ~protocol_state_view:current_state_view ~signature_kind !sl
              cmds_left cmds_applied_this_iter (init_pks init_state) ;
            ( diff
            , ( List.tl_exn proofs_available_left
              , Mina_numbers.Global_slot_since_genesis.succ global_slot ) ) )
      in
      assert (List.is_empty proofs_available_left)

    let pending_coinbase_test ~signature_kind prover =
      let g =
        let open Quickcheck.Generator.Let_syntax in
        let%bind ledger_init_state, cmds, iters =
          gen_below_capacity ~signature_kind ~extra_blocks:true ()
        in
        let%bind proofs_available =
          Quickcheck_lib.map_gens iters ~f:(fun cmds_opt ->
              Int.gen_incl 0 (3 * Option.value_exn cmds_opt) )
        in
        let%map global_slot = Quickcheck.Generator.small_positive_int in
        (ledger_init_state, cmds, iters, proofs_available, global_slot)
      in
      Quickcheck.test g ~trials:5
        ~f:(fun (ledger_init_state, cmds, iters, proofs_available, global_slot)
           ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl test_mask ->
              test_pending_coinbase ~global_slot ~signature_kind
                ledger_init_state cmds iters proofs_available sl test_mask
                prover ) )

    let%test_unit "Validate pending coinbase for random number of \
                   commands-random number of proofs-one prover)" =
      pending_coinbase_test ~signature_kind:Mina_signature_kind.Testnet
        `One_prover

    let%test_unit "Validate pending coinbase for random number of \
                   commands-random number of proofs-many provers)" =
      pending_coinbase_test ~signature_kind:Mina_signature_kind.Testnet
        `Many_provers

    let timed_account n =
      let keypair =
        Quickcheck.random_value
          ~seed:(`Deterministic (sprintf "timed_account_%d" n))
          Keypair.gen
      in
      let account_id =
        Account_id.create
          (Public_key.compress keypair.public_key)
          Token_id.default
      in
      let balance = Balance.of_mina_int_exn 100 in
      (*Should fully vest by slot = 7*)
      let acc =
        Account.create_timed account_id balance ~initial_minimum_balance:balance
          ~cliff_time:(Mina_numbers.Global_slot_since_genesis.of_int 4)
          ~cliff_amount:Amount.zero
          ~vesting_period:(Mina_numbers.Global_slot_span.of_int 2)
          ~vesting_increment:(Amount.of_mina_int_exn 50)
        |> Or_error.ok_exn
      in
      (keypair, acc)

    let untimed_account n =
      let keypair =
        Quickcheck.random_value
          ~seed:(`Deterministic (sprintf "untimed_account_%d" n))
          Keypair.gen
      in
      let account_id =
        Account_id.create
          (Public_key.compress keypair.public_key)
          Token_id.default
      in
      let balance = Balance.of_mina_int_exn 100 in
      let acc = Account.create account_id balance in
      (keypair, acc)

    let supercharge_coinbase_test ~(self : Account.t) ~(delegator : Account.t)
        ~block_count ~signature_kind f_expected_balance sl =
      let coinbase_receiver = self in
      let init_balance = coinbase_receiver.balance in
      let check_receiver_account sl count =
        let location =
          Ledger.location_of_account (Sl.ledger sl)
            (Account.identifier coinbase_receiver)
          |> Option.value_exn
        in
        let account = Ledger.get (Sl.ledger sl) location |> Option.value_exn in
        [%test_eq: Balance.t]
          (f_expected_balance count init_balance)
          account.balance
      in
      Deferred.List.iter
        (List.init block_count ~f:(( + ) 1))
        ~f:(fun block_count ->
          let global_slot =
            Mina_numbers.Global_slot_since_genesis.of_int block_count
          in
          let current_state, current_state_view =
            dummy_state_and_view ~global_slot ()
          in
          let state_and_body_hash =
            let state_hashes = Mina_state.Protocol_state.hashes current_state in
            ( state_hashes.state_hash
            , state_hashes.state_body_hash |> Option.value_exn )
          in
          let%bind _ =
            create_and_apply_with_state_body_hash ~winner:delegator.public_key
              ~coinbase_receiver:coinbase_receiver.public_key sl
              ~current_state_view
              ~global_slot:
                (Mina_numbers.Global_slot_since_genesis.of_int block_count)
              ~state_and_body_hash ~signature_kind Sequence.empty
              (stmt_to_work_zero_fee ~prover:self.public_key)
          in
          check_receiver_account !sl block_count ;
          return () )

    let normal_coinbase = constraint_constants.coinbase_amount

    let scale_exn amt i = Amount.scale amt i |> Option.value_exn

    let supercharged_coinbase =
      scale_exn constraint_constants.coinbase_amount
        constraint_constants.supercharged_coinbase_factor

    let g = Ledger.gen_initial_ledger_state

    let%test_unit "Supercharged coinbase - staking" =
      let signature_kind = Mina_signature_kind.Testnet in
      let keypair_self, self = timed_account 1 in
      let slots_with_locked_tokens =
        7
        (*calculated from the timing values for timed_accounts*)
      in
      let block_count = slots_with_locked_tokens + 5 in
      let f_expected_balance block_no init_balance =
        if block_no <= slots_with_locked_tokens then
          Balance.add_amount init_balance (scale_exn normal_coinbase block_no)
          |> Option.value_exn
        else
          (* init balance +
                (normal_coinbase * slots_with_locked_tokens) +
                (supercharged_coinbase * remaining slots))*)
          Balance.add_amount
            ( Balance.add_amount init_balance
                (scale_exn normal_coinbase slots_with_locked_tokens)
            |> Option.value_exn )
            (scale_exn supercharged_coinbase
               (block_no - slots_with_locked_tokens) )
          |> Option.value_exn
      in
      Quickcheck.test g ~trials:1 ~f:(fun ledger_init_state ->
          let ledger_init_state =
            Array.append
              [| ( keypair_self
                 , Balance.to_amount self.balance
                 , self.nonce
                 , self.timing )
              |]
              ledger_init_state
          in
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              supercharge_coinbase_test ~self ~signature_kind ~delegator:self
                ~block_count f_expected_balance sl ) )

    let%test_unit "Supercharged coinbase - unlocked account delegating to \
                   locked account" =
      let signature_kind = Mina_signature_kind.Testnet in
      let keypair_self, locked_self = timed_account 1 in
      let keypair_delegator, unlocked_delegator = untimed_account 1 in
      let slots_with_locked_tokens =
        7
        (*calculated from the timing values for timed_accounts*)
      in
      let block_count = slots_with_locked_tokens + 2 in
      let f_expected_balance block_no init_balance =
        Balance.add_amount init_balance
          (scale_exn supercharged_coinbase block_no)
        |> Option.value_exn
      in
      Quickcheck.test g ~trials:1 ~f:(fun ledger_init_state ->
          let ledger_init_state =
            Array.append
              [| ( keypair_self
                 , Balance.to_amount locked_self.balance
                 , locked_self.nonce
                 , locked_self.timing )
               ; ( keypair_delegator
                 , Balance.to_amount unlocked_delegator.balance
                 , unlocked_delegator.nonce
                 , unlocked_delegator.timing )
              |]
              ledger_init_state
          in
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              supercharge_coinbase_test ~signature_kind ~self:locked_self
                ~delegator:unlocked_delegator ~block_count f_expected_balance sl ) )

    let%test_unit "Supercharged coinbase - locked account delegating to \
                   unlocked account" =
      let signature_kind = Mina_signature_kind.Testnet in
      let keypair_self, unlocked_self = untimed_account 1 in
      let keypair_delegator, locked_delegator = timed_account 1 in
      let slots_with_locked_tokens =
        7
        (*calculated from the timing values for the timed_account*)
      in
      let block_count = slots_with_locked_tokens + 2 in
      let f_expected_balance block_no init_balance =
        if block_no <= slots_with_locked_tokens then
          Balance.add_amount init_balance (scale_exn normal_coinbase block_no)
          |> Option.value_exn
        else
          (* init balance +
                (normal_coinbase * slots_with_locked_tokens) +
                (supercharged_coinbase * remaining slots))*)
          Balance.add_amount
            ( Balance.add_amount init_balance
                (scale_exn normal_coinbase slots_with_locked_tokens)
            |> Option.value_exn )
            (scale_exn supercharged_coinbase
               (block_no - slots_with_locked_tokens) )
          |> Option.value_exn
      in
      Quickcheck.test g ~trials:1 ~f:(fun ledger_init_state ->
          let ledger_init_state =
            Array.append
              [| ( keypair_self
                 , Balance.to_amount unlocked_self.balance
                 , unlocked_self.nonce
                 , unlocked_self.timing )
               ; ( keypair_delegator
                 , Balance.to_amount locked_delegator.balance
                 , locked_delegator.nonce
                 , locked_delegator.timing )
              |]
              ledger_init_state
          in
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              supercharge_coinbase_test ~signature_kind ~self:unlocked_self
                ~delegator:locked_delegator ~block_count f_expected_balance sl ) )

    let%test_unit "Supercharged coinbase - locked account delegating to locked \
                   account" =
      let signature_kind = Mina_signature_kind.Testnet in
      let keypair_self, locked_self = timed_account 1 in
      let keypair_delegator, locked_delegator = timed_account 2 in
      let slots_with_locked_tokens =
        7
        (*calculated from the timing values for timed_accounts*)
      in
      let block_count = slots_with_locked_tokens in
      let f_expected_balance block_no init_balance =
        (*running the test as long as both the accounts remain locked and hence normal coinbase in all the blocks*)
        Balance.add_amount init_balance (scale_exn normal_coinbase block_no)
        |> Option.value_exn
      in
      Quickcheck.test g ~trials:1 ~f:(fun ledger_init_state ->
          let ledger_init_state =
            Array.append
              [| ( keypair_self
                 , Balance.to_amount locked_self.balance
                 , locked_self.nonce
                 , locked_self.timing )
               ; ( keypair_delegator
                 , Balance.to_amount locked_delegator.balance
                 , locked_delegator.nonce
                 , locked_delegator.timing )
              |]
              ledger_init_state
          in
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              supercharge_coinbase_test ~signature_kind ~self:locked_self
                ~delegator:locked_delegator ~block_count f_expected_balance sl ) )

    let command_insufficient_funds ~signature_kind =
      let open Quickcheck.Generator.Let_syntax in
      let%map ledger_init_state = Ledger.gen_initial_ledger_state
      and global_slot = Quickcheck.Generator.small_positive_int in
      let kp, balance, nonce, _ = ledger_init_state.(0) in
      let receiver_pk =
        Quickcheck.random_value ~seed:(`Deterministic "receiver_pk")
          Public_key.Compressed.gen
      in
      let insufficient_account_creation_fee =
        Currency.Fee.to_nanomina_int constraint_constants.account_creation_fee
        / 2
        |> Currency.Amount.of_nanomina_int_exn
      in
      let source_pk = Public_key.compress kp.public_key in
      let body =
        Signed_command_payload.Body.Payment
          Payment_payload.Poly.
            { receiver_pk; amount = insufficient_account_creation_fee }
      in
      let fee = Currency.Amount.to_fee balance in
      let payload =
        Signed_command.Payload.create ~fee ~fee_payer_pk:source_pk ~nonce
          ~memo:Signed_command_memo.dummy ~valid_until:None ~body
      in
      let signed_command =
        User_command.Signed_command
          (Signed_command.sign ~signature_kind kp payload)
      in
      (ledger_init_state, signed_command, global_slot)

    let%test_unit "Commands with Insufficient funds are not included" =
      let logger = Logger.null () in
      Quickcheck.test
        (command_insufficient_funds ~signature_kind:Mina_signature_kind.Testnet)
        ~trials:1 ~f:(fun (ledger_init_state, invalid_command, global_slot) ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let global_slot =
                Mina_numbers.Global_slot_since_genesis.of_int global_slot
              in
              let current_state_view = dummy_state_view ~global_slot () in
              let diff_result =
                Sl.create_diff ~constraint_constants ~global_slot !sl ~logger
                  ~current_state_view
                  ~transactions_by_fee:(Sequence.of_list [ invalid_command ])
                  ~get_completed_work:(stmt_to_work_zero_fee ~prover:self_pk)
                  ~coinbase_receiver ~supercharge_coinbase:false
                  ~zkapp_cmd_limit:None
              in
              ( match diff_result with
              | Ok (diff, _invalid_txns) ->
                  assert (
                    List.is_empty
                      (Staged_ledger_diff.With_valid_signatures_and_proofs
                       .commands diff ) )
              | Error e ->
                  Error.raise (Pre_diff_info.Error.to_error e) ) ;
              Deferred.unit ) )

    let%test_unit "Blocks having commands with insufficient funds are rejected"
        =
      let logger = Logger.null () in
      let signature_kind = Mina_signature_kind.Testnet in
      let g =
        let open Quickcheck.Generator.Let_syntax in
        let%map ledger_init_state = Ledger.gen_initial_ledger_state
        and global_slot = Quickcheck.Generator.small_positive_int in
        let command (kp : Keypair.t) (balance : Currency.Amount.t)
            (nonce : Account.Nonce.t) (validity : [ `Valid | `Invalid ]) =
          let receiver_pk =
            Quickcheck.random_value ~seed:(`Deterministic "receiver_pk")
              Public_key.Compressed.gen
          in
          let account_creation_fee, fee =
            match validity with
            | `Valid ->
                let account_creation_fee =
                  constraint_constants.account_creation_fee
                  |> Currency.Amount.of_fee
                in
                ( account_creation_fee
                , Currency.Amount.to_fee
                    ( Currency.Amount.sub balance account_creation_fee
                    |> Option.value_exn ) )
            | `Invalid ->
                (* Not enough account creation fee and using full balance for fee*)
                ( Currency.Fee.to_nanomina_int
                    constraint_constants.account_creation_fee
                  / 2
                  |> Currency.Amount.of_nanomina_int_exn
                , Currency.Amount.to_fee balance )
          in
          let fee_payer_pk = Public_key.compress kp.public_key in
          let body =
            Signed_command_payload.Body.Payment
              Payment_payload.Poly.
                { receiver_pk; amount = account_creation_fee }
          in
          let payload =
            Signed_command.Payload.create ~fee ~fee_payer_pk ~nonce
              ~memo:Signed_command_memo.dummy ~valid_until:None ~body
          in
          User_command.Signed_command
            (Signed_command.sign ~signature_kind kp payload)
        in
        let signed_command =
          let kp, balance, nonce, _ = ledger_init_state.(0) in
          command kp balance nonce `Valid
        in
        let invalid_command =
          let kp, balance, nonce, _ = ledger_init_state.(1) in
          command kp balance nonce `Invalid
        in
        (ledger_init_state, signed_command, invalid_command, global_slot)
      in
      Quickcheck.test g ~trials:1
        ~f:(fun (ledger_init_state, valid_command, invalid_command, global_slot)
           ->
          async_with_ledgers ledger_init_state
            (fun ~snarked_ledger:_ sl _test_mask ->
              let global_slot =
                Mina_numbers.Global_slot_since_genesis.of_int global_slot
              in
              let current_state, current_state_view =
                dummy_state_and_view ~global_slot ()
              in
              let state_and_body_hash =
                let state_hashes =
                  Mina_state.Protocol_state.hashes current_state
                in
                ( state_hashes.state_hash
                , state_hashes.state_body_hash |> Option.value_exn )
              in
              let diff_result =
                Sl.create_diff ~constraint_constants ~global_slot !sl ~logger
                  ~current_state_view
                  ~transactions_by_fee:(Sequence.of_list [ valid_command ])
                  ~get_completed_work:(stmt_to_work_zero_fee ~prover:self_pk)
                  ~coinbase_receiver ~supercharge_coinbase:false
                  ~zkapp_cmd_limit:None
              in
              match diff_result with
              | Error e ->
                  Error.raise (Pre_diff_info.Error.to_error e)
              | Ok (diff, _invalid_txns) -> (
                  assert (
                    List.length
                      (Staged_ledger_diff.With_valid_signatures_and_proofs
                       .commands diff )
                    = 1 ) ;
                  let f, s = diff.diff in
                  let failed_command =
                    With_status.
                      { data = invalid_command
                      ; status =
                          Transaction_status.Failed
                            Transaction_status.Failure.(
                              Collection.of_single_failure
                                Amount_insufficient_to_create_account)
                      }
                  in
                  (*Replace the valid command with an invalid command)*)
                  let diff =
                    { Staged_ledger_diff.With_valid_signatures_and_proofs.diff =
                        ({ f with commands = [ failed_command ] }, s)
                    }
                  in
                  match%map
                    Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                      ~constraint_constants ~global_slot !sl
                      (Staged_ledger_diff.forget diff)
                      ~logger ~verifier ~get_completed_work:(Fn.const None)
                      ~current_state_view ~state_and_body_hash
                      ~coinbase_receiver ~supercharge_coinbase:false
                      ~zkapp_cmd_limit_hardcap ~signature_kind
                  with
                  | Ok _x ->
                      assert false
                  (*TODO: check transaction logic errors here. Verified that the error is here is [The source account has an insufficient balance]*)
                  | Error (Staged_ledger_error.Unexpected _ as e) ->
                      [%log info] "Error %s" (Staged_ledger_error.to_string e) ;
                      assert true
                  | Error _ ->
                      assert false ) ) )

    let gen_spec_keypair_and_global_slot =
      let open Quickcheck.Generator.Let_syntax in
      let%bind test_spec = Mina_transaction_logic.For_tests.Test_spec.gen in
      let pks =
        Public_key.Compressed.Set.of_list
          (List.map (Array.to_list test_spec.init_ledger) ~f:(fun s ->
               Public_key.compress (fst s).public_key ) )
      in
      let%map kp =
        Quickcheck.Generator.filter Keypair.gen ~f:(fun kp ->
            not
              (Public_key.Compressed.Set.mem pks
                 (Public_key.compress kp.public_key) ) )
      and global_slot = Quickcheck.Generator.small_positive_int in
      (test_spec, kp, global_slot)

    let%test_unit "When creating diff, invalid commands would be skipped" =
      let signature_kind = Mina_signature_kind.Testnet in
      let gen =
        let open Quickcheck.Generator.Let_syntax in
        let%bind spec_keypair_and_slot = gen_spec_keypair_and_global_slot in
        let%map signed_commands_or_zkapps =
          List.gen_with_length 7 Bool.quickcheck_generator
        in
        (spec_keypair_and_slot, signed_commands_or_zkapps |> List.to_array)
      in
      Async.Thread_safe.block_on_async_exn
      @@ fun () ->
      Async.Quickcheck.async_test ~trials:20 gen
        ~f:(fun
             ( ({ init_ledger; _ }, new_kp, global_slot)
             , signed_commands_or_zkapps )
           ->
          let open Transaction_snark.For_tests in
          let zkapp_pk = Public_key.compress new_kp.public_key in
          let ledger =
            Ledger.create ~depth:constraint_constants.ledger_depth ()
          in
          Mina_transaction_logic.For_tests.Init_ledger.init
            (module Ledger.Ledger_inner)
            init_ledger ledger ;
          Transaction_snark.For_tests.create_trivial_zkapp_account
            ~permissions:Permissions.Account.user_default ~vk ~ledger zkapp_pk ;
          let sl = Sl.create_exn ~constraint_constants ~ledger in
          [%log info] "signed commands or zkapps"
            ~metadata:
              [ ( "signed_commands_or_zkapps"
                , `List
                    (List.map (Array.to_list signed_commands_or_zkapps)
                       ~f:(fun b -> `Bool b) ) )
              ] ;
          let default_fee = Fee.of_nanomina_int_exn 2_000_000 in
          let default_amount = Amount.of_mina_int_exn 1 in
          let mk_signed_command ~(fee_payer : Keypair.t) ~(receiver : Keypair.t)
              ?(amount = default_amount) ~(nonce : Account.Nonce.t) () =
            let body =
              Signed_command_payload.Body.Payment
                Payment_payload.Poly.
                  { receiver_pk = Public_key.compress receiver.public_key
                  ; amount
                  }
            in
            let payload =
              Signed_command.Payload.create ~fee:default_fee
                ~fee_payer_pk:Public_key.(compress fee_payer.public_key)
                ~nonce ~memo:Signed_command_memo.dummy ~valid_until:None ~body
            in
            User_command.Signed_command
              (Signed_command.sign ~signature_kind fee_payer payload)
          in
          let mk_zkapp_command ~(fee_payer : Keypair.t) ?(fee = default_fee)
              ~(nonce : Account.Nonce.t) () =
            let spec : Update_states_spec.t =
              { sender = (new_kp, Account.Nonce.zero)
              ; fee
              ; fee_payer = Some (fee_payer, nonce)
              ; receivers = []
              ; amount = default_amount
              ; zkapp_account_keypairs = [ new_kp ]
              ; memo = Signed_command_memo.dummy
              ; new_zkapp_account = false
              ; snapp_update =
                  { Account_update.Update.dummy with
                    delegate = Zkapp_basic.Set_or_keep.Set zkapp_pk
                  }
              ; current_auth = Permissions.Auth_required.Signature
              ; call_data = Snark_params.Tick.Field.zero
              ; events = []
              ; actions = []
              ; preconditions = None
              }
            in
            let%map zkapp_command =
              Transaction_snark.For_tests.update_states
                ~zkapp_prover_and_vk:(zkapp_prover, Async.Deferred.return vk)
                ~constraint_constants spec
            in
            let valid_zkapp_command =
              Zkapp_command.Valid.For_tests.to_valid ~failed:false
                ~find_vk:(find_vk ledger) zkapp_command
              |> Or_error.ok_exn
            in
            User_command.Zkapp_command valid_zkapp_command
          in
          let mk_user_command ~signed_command_or_zkapp ~fee_payer ~receiver
              ?amount ~nonce () =
            match signed_command_or_zkapp with
            | true ->
                return
                @@ mk_signed_command ~fee_payer ~receiver ?amount ~nonce ()
            | false ->
                mk_zkapp_command ~fee_payer
                  ?fee:
                    (Option.map amount ~f:(fun amount -> Amount.to_fee amount))
                  ~nonce ()
          in
          let fee_payer, _ = init_ledger.(0) in
          let fee_payer1, _ = init_ledger.(2) in
          let receiver, _ = init_ledger.(1) in
          let%bind valid_command_1 =
            mk_user_command
              ~signed_command_or_zkapp:signed_commands_or_zkapps.(0)
              ~fee_payer ~receiver ~nonce:(Account.Nonce.of_int 0) ()
          and valid_command_2 =
            mk_user_command
              ~signed_command_or_zkapp:signed_commands_or_zkapps.(1)
              ~fee_payer ~receiver ~nonce:(Account.Nonce.of_int 1) ()
          and invalid_command_3 =
            mk_user_command
              ~signed_command_or_zkapp:signed_commands_or_zkapps.(2)
              ~fee_payer ~receiver ~amount:Amount.max_int
              ~nonce:(Account.Nonce.of_int 2) ()
          and invalid_command_4 =
            mk_user_command
              ~signed_command_or_zkapp:signed_commands_or_zkapps.(3)
              ~fee_payer ~receiver ~nonce:(Account.Nonce.of_int 3) ()
          and valid_command_5 =
            mk_user_command
              ~signed_command_or_zkapp:signed_commands_or_zkapps.(4)
              ~fee_payer ~receiver ~nonce:(Account.Nonce.of_int 2) ()
          and invalid_command_6 =
            mk_user_command
              ~signed_command_or_zkapp:signed_commands_or_zkapps.(5)
              ~fee_payer ~receiver ~nonce:(Account.Nonce.of_int 4) ()
          and valid_command_7 =
            mk_user_command
              ~signed_command_or_zkapp:signed_commands_or_zkapps.(6)
              ~fee_payer:fee_payer1 ~receiver ~nonce:(Account.Nonce.of_int 0) ()
          in
          let global_slot =
            Mina_numbers.Global_slot_since_genesis.of_int global_slot
          in
          let current_state, current_state_view =
            dummy_state_and_view ~global_slot ()
          in
          let state_and_body_hash =
            let state_hashes = Mina_state.Protocol_state.hashes current_state in
            ( state_hashes.state_hash
            , state_hashes.state_body_hash |> Option.value_exn )
          in
          match
            Sl.create_diff ~constraint_constants ~global_slot sl ~logger
              ~current_state_view
              ~transactions_by_fee:
                (Sequence.of_list
                   [ valid_command_1
                   ; valid_command_2
                   ; invalid_command_3
                   ; invalid_command_4
                   ; valid_command_5
                   ; invalid_command_6
                   ; valid_command_7
                   ] )
              ~get_completed_work:(stmt_to_work_zero_fee ~prover:self_pk)
              ~coinbase_receiver ~supercharge_coinbase:false
              ~zkapp_cmd_limit:None
          with
          | Error e ->
              Error.raise (Pre_diff_info.Error.to_error e)
          | Ok (diff, invalid_txns) -> (
              let valid_commands =
                Staged_ledger_diff.With_valid_signatures_and_proofs.commands
                  diff
                |> List.map ~f:(fun { data; _ } ->
                       User_command.forget_check data )
              in
              assert (
                List.equal User_command.equal_ignoring_proofs_and_hashes_and_aux
                  valid_commands
                  ( [ valid_command_1
                    ; valid_command_2
                    ; valid_command_5
                    ; valid_command_7
                    ]
                  |> List.map ~f:(fun cmd -> User_command.forget_check cmd) ) ) ;
              assert (List.length invalid_txns = 3) ;
              match%bind
                Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                  ~constraint_constants ~global_slot sl
                  (Staged_ledger_diff.forget diff)
                  ~logger ~verifier ~get_completed_work:(Fn.const None)
                  ~current_state_view ~state_and_body_hash ~coinbase_receiver
                  ~supercharge_coinbase:false ~zkapp_cmd_limit_hardcap
                  ~signature_kind
              with
              | Ok _x -> (
                  let valid_command_1_with_status =
                    With_status.
                      { data = valid_command_1
                      ; status = Transaction_status.Applied
                      }
                  in
                  let invalid_command_3_with_status =
                    With_status.
                      { data = invalid_command_3
                      ; status = Transaction_status.Applied
                      }
                  in
                  let invalid_command_4_with_status =
                    With_status.
                      { data = invalid_command_4
                      ; status = Transaction_status.Applied
                      }
                  in
                  let valid_command_7_with_status =
                    With_status.
                      { data = valid_command_7
                      ; status = Transaction_status.Applied
                      }
                  in
                  let f, s = diff.diff in
                  let diff =
                    { Staged_ledger_diff.With_valid_signatures_and_proofs.diff =
                        ( { f with
                            commands =
                              [ valid_command_1_with_status
                              ; invalid_command_3_with_status
                              ; invalid_command_4_with_status
                              ; valid_command_7_with_status
                              ]
                          }
                        , s )
                    }
                  in
                  match%map
                    Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                      ~constraint_constants ~global_slot sl
                      (Staged_ledger_diff.forget diff)
                      ~logger ~verifier ~get_completed_work:(Fn.const None)
                      ~current_state_view ~state_and_body_hash
                      ~coinbase_receiver ~supercharge_coinbase:false
                      ~zkapp_cmd_limit_hardcap ~signature_kind
                  with
                  | Ok _x ->
                      assert false
                  | Error _e ->
                      assert true )
              | Error e ->
                  [%log info] "Error %s" (Staged_ledger_error.to_string e) ;
                  assert false ) )

    let rec lift_deferred_zkapp_commands cmds =
      match cmds with
      | { With_status.status; data } :: cmds' ->
          let%bind data' = data in
          let%map cmds'' = lift_deferred_zkapp_commands cmds' in
          { With_status.status; data = User_command.Zkapp_command data' }
          :: cmds''
      | [] ->
          return []

    let test_staged_ledger_diff_validity ~signature_kind ~expectation
        ~setup_test =
      let make_account () =
        let keypair = Keypair.create () in
        let pubkey = Public_key.compress keypair.public_key in
        let account =
          Account.create
            (Account_id.create pubkey Token_id.default)
            (Balance.of_mina_int_exn 10_000)
        in
        (account, keypair)
      in
      let get_location ledger account =
        account |> Account.identifier
        |> Ledger.location_of_account ledger
        |> Option.value_exn
      in
      let account_a, keypair_a = make_account () in
      let account_b, keypair_b = make_account () in
      let init_ledger : Mina_transaction_logic.For_tests.Init_ledger.t =
        let balance = Fn.compose Unsigned.UInt64.to_int64 Balance.to_uint64 in
        [| (keypair_a, balance account_a.balance)
         ; (keypair_b, balance account_b.balance)
         ; (coinbase_receiver_keypair, 0L)
        |]
      in
      Ledger.with_ledger ~depth:constraint_constants.ledger_depth
        ~f:(fun ledger ->
          Async.Thread_safe.block_on_async_exn (fun () ->
              Mina_transaction_logic.For_tests.Init_ledger.init
                (module Ledger.Ledger_inner)
                init_ledger ledger ;
              (* we could predict these based on the init ledger, but best to use the proper API *)
              let location_a = get_location ledger account_a in
              let location_b = get_location ledger account_b in
              let%bind cmds =
                setup_test ledger
                  (account_a, keypair_a.private_key, location_a)
                  (account_b, keypair_b.private_key, location_b)
              in
              (*
            let cmds = List.map cmds ~f:(fun cmd ->
              (* this is a test, so it's fine *)
              let (`If_this_is_used_it_should_have_a_comment_justifying_it cmd) = User_command.to_valid_unsafe cmd in
              cmd)
            in
            *)
              let diff : Staged_ledger_diff.t =
                let pre_diff :
                    Staged_ledger_diff.Pre_diff_with_at_most_two_coinbase.t =
                  { completed_works = []
                  ; commands = cmds
                  ; coinbase = One None
                  ; internal_command_statuses = [ Applied ]
                  }
                in
                { diff = (pre_diff, None) }
              in
              let sl = Sl.create_exn ~constraint_constants ~ledger in
              let global_slot =
                Mina_numbers.Global_slot_since_genesis.of_int 1
              in
              let current_state, current_state_view =
                dummy_state_and_view ~global_slot ()
              in
              let state_and_body_hash =
                let state_hashes =
                  Mina_state.Protocol_state.hashes current_state
                in
                ( state_hashes.state_hash
                , state_hashes.state_body_hash |> Option.value_exn )
              in
              let%map result =
                apply ~logger ~constraint_constants ~global_slot
                  ~get_completed_work:(Fn.const None) ~verifier
                  ~current_state_view ~state_and_body_hash ~coinbase_receiver
                  ~supercharge_coinbase:false sl diff ~zkapp_cmd_limit_hardcap
                  ~signature_kind ~snarked_up_to_height:Mina_numbers.Length.zero
              in
              match (expectation, result) with
              | `Accept, Ok _ | `Reject, Error _ ->
                  ()
              | `Accept, Error _ ->
                  failwith
                    "expected staged ledger diff to be accepted, but it was \
                     rejected"
              | `Reject, Ok _ ->
                  failwith
                    "expected staged ledger diff to be rejected, but it was \
                     accepted" ) )

    let mk_basic_node ?(preconditions = Account_update.Preconditions.accept)
        ?(update = Account_update.Update.noop) ~(account : Account.t)
        ~(authorization : Account_update.Authorization_kind.t) () =
      Zkapp_command_builder.mk_node
        { public_key = account.public_key
        ; token_id = account.token_id
        ; update
        ; balance_change = Amount.Signed.zero
        ; increment_nonce = false
        ; events = []
        ; actions = []
        ; call_data = Pickles.Impls.Step.Field.Constant.zero
        ; call_depth = 0
        ; preconditions
        ; use_full_commitment = true
        ; implicit_account_creation_fee = false
        ; may_use_token = Account_update.May_use_token.No
        ; authorization_kind = authorization
        }
        []

    let mk_basic_zkapp_command ?prover ~keymap ~fee ~fee_payer_pk
        ~fee_payer_nonce nodes =
      let open Zkapp_command_builder in
      mk_forest nodes
      |> mk_zkapp_command ~fee ~fee_payer_pk ~fee_payer_nonce
      |> replace_authorizations ?prover ~keymap

    let%test_unit "Setting verification keys across differing accounts" =
      test_staged_ledger_diff_validity
        ~signature_kind:Mina_signature_kind.Testnet ~expectation:`Accept
        ~setup_test:(fun _ledger (a, privkey_a, _loc_a) (b, privkey_b, _loc_b)
                    ->
          let `VK vk_a, `Prover prover_a =
            Transaction_snark.For_tests.create_trivial_snapp ~unique_id:0 ()
          in
          let%bind.Async.Deferred vk_a = vk_a in
          let `VK vk_b, `Prover _prover_b =
            Transaction_snark.For_tests.create_trivial_snapp ~unique_id:1 ()
          in
          let%bind.Async.Deferred vk_b = vk_b in
          let keymap =
            Public_key.Compressed.Map.of_alist_exn
              [ (a.public_key, privkey_a); (b.public_key, privkey_b) ]
          in
          lift_deferred_zkapp_commands
            [ (* command from A that sets a new verification key *)
              { status = Applied
              ; data =
                  mk_basic_zkapp_command ~keymap
                    ~fee:
                      (Fee.to_nanomina_int
                         Genesis_constants.For_unit_tests.t
                           .minimum_user_command_fee )
                    ~fee_payer_pk:a.public_key
                    ~fee_payer_nonce:(Unsigned.UInt32.of_int 0)
                    [ mk_basic_node ~account:a ~authorization:Signature
                        ~update:
                          { Account_update.Update.noop with
                            verification_key = Zkapp_basic.Set_or_keep.Set vk_a
                          }
                        ()
                    ]
              }
            ; (* command from B that sets a different verification key *)
              { status = Applied
              ; data =
                  mk_basic_zkapp_command ~keymap
                    ~fee:
                      (Fee.to_nanomina_int
                         Genesis_constants.For_unit_tests.t
                           .minimum_user_command_fee )
                    ~fee_payer_pk:a.public_key
                    ~fee_payer_nonce:(Unsigned.UInt32.of_int 1)
                    [ mk_basic_node ~account:b ~authorization:Signature
                        ~update:
                          { Account_update.Update.noop with
                            verification_key = Zkapp_basic.Set_or_keep.Set vk_b
                          }
                        ()
                    ]
              }
            ; (* proven command from A that is valid against the previously set verification key *)
              { status = Applied
              ; data =
                  mk_basic_zkapp_command ~prover:prover_a ~keymap
                    ~fee:
                      (Fee.to_nanomina_int
                         Genesis_constants.For_unit_tests.t
                           .minimum_user_command_fee )
                    ~fee_payer_pk:a.public_key
                    ~fee_payer_nonce:(Unsigned.UInt32.of_int 2)
                    [ mk_basic_node ~account:a ~authorization:(Proof vk_a.hash)
                        ()
                    ]
              }
            ] )

    let%test_unit "Verification keys set in failed commands should not be \
                   usable later" =
      test_staged_ledger_diff_validity
        ~signature_kind:Mina_signature_kind.Testnet ~expectation:`Accept
        ~setup_test:(fun _ledger (a, privkey_a, _loc_a) (_b, _privkey_b, _loc_b)
                    ->
          let `VK vk_a, `Prover prover_a =
            Transaction_snark.For_tests.create_trivial_snapp ~unique_id:0 ()
          in
          let%bind.Async.Deferred vk_a = vk_a in
          let `VK vk_b, `Prover _prover_b =
            Transaction_snark.For_tests.create_trivial_snapp ~unique_id:1 ()
          in
          let%bind.Async.Deferred vk_b = vk_b in
          let keymap =
            Public_key.Compressed.Map.of_alist_exn [ (a.public_key, privkey_a) ]
          in
          lift_deferred_zkapp_commands
            [ (* successful command from A that sets verification key *)
              { status = Applied
              ; data =
                  mk_basic_zkapp_command ~keymap
                    ~fee:
                      (Fee.to_nanomina_int
                         Genesis_constants.For_unit_tests.t
                           .minimum_user_command_fee )
                    ~fee_payer_pk:a.public_key
                    ~fee_payer_nonce:(Unsigned.UInt32.of_int 0)
                    [ mk_basic_node ~account:a ~authorization:Signature
                        ~update:
                          { Account_update.Update.noop with
                            verification_key = Zkapp_basic.Set_or_keep.Set vk_a
                          }
                        ()
                    ]
              }
              (* failing command from A that sets another verification key *)
            ; { status =
                  Failed [ []; [ Account_nonce_precondition_unsatisfied ] ]
              ; data =
                  mk_basic_zkapp_command ~keymap
                    ~fee:
                      (Fee.to_nanomina_int
                         Genesis_constants.For_unit_tests.t
                           .minimum_user_command_fee )
                    ~fee_payer_pk:a.public_key
                    ~fee_payer_nonce:(Unsigned.UInt32.of_int 1)
                    [ mk_basic_node ~account:a ~authorization:Signature
                        ~preconditions:
                          { Account_update.Preconditions.accept with
                            account =
                              Zkapp_precondition.Account.nonce
                                (Account.Nonce.of_int 0)
                          }
                        ~update:
                          { Account_update.Update.noop with
                            verification_key = Zkapp_basic.Set_or_keep.Set vk_b
                          }
                        ()
                    ]
              }
            ; (* proven command from A that is valid against the first verification key only *)
              { status = Applied
              ; data =
                  mk_basic_zkapp_command ~prover:prover_a ~keymap
                    ~fee:
                      (Fee.to_nanomina_int
                         Genesis_constants.For_unit_tests.t
                           .minimum_user_command_fee )
                    ~fee_payer_pk:a.public_key
                    ~fee_payer_nonce:(Unsigned.UInt32.of_int 2)
                    [ mk_basic_node ~account:a ~authorization:(Proof vk_a.hash)
                        ()
                    ]
              }
            ] )

    let%test_unit "Mismatched verification keys in zkApp accounts and \
                   transactions" =
      let signature_kind = Mina_signature_kind.Testnet in
      let open Transaction_snark.For_tests in
      Quickcheck.test ~trials:1 gen_spec_keypair_and_global_slot
        ~f:(fun ({ init_ledger; specs = _ }, new_kp, global_slot) ->
          let fee = Fee.of_nanomina_int_exn 1_000_000 in
          let amount = Amount.of_mina_int_exn 10 in
          let snapp_pk = Signature_lib.Public_key.compress new_kp.public_key in
          let snapp_update =
            { Account_update.Update.dummy with
              delegate = Zkapp_basic.Set_or_keep.Set snapp_pk
            }
          in
          let memo = Signed_command_memo.dummy in
          let test_spec : Update_states_spec.t =
            { sender = (new_kp, Mina_base.Account.Nonce.zero)
            ; fee
            ; fee_payer = None
            ; receivers = []
            ; amount
            ; zkapp_account_keypairs = [ new_kp ]
            ; memo
            ; new_zkapp_account = false
            ; snapp_update
            ; current_auth = Permissions.Auth_required.Proof
            ; call_data = Snark_params.Tick.Field.zero
            ; events = []
            ; actions = []
            ; preconditions = None
            }
          in
          Ledger.with_ledger ~depth:constraint_constants.ledger_depth
            ~f:(fun ledger ->
              Async.Thread_safe.block_on_async_exn (fun () ->
                  Mina_transaction_logic.For_tests.Init_ledger.init
                    (module Ledger.Ledger_inner)
                    init_ledger ledger ;
                  (* create a zkApp account *)
                  let snapp_permissions =
                    let default = Permissions.Account.user_default in
                    { default with
                      set_delegate = Permissions.Auth_required.Proof
                    }
                  in
                  let snapp_account_id =
                    Account_id.create snapp_pk Token_id.default
                  in
                  let dummy_vk =
                    let data = Pickles.Side_loaded.Verification_key.dummy in
                    let hash = Zkapp_account.digest_vk data in
                    ({ data; hash } : _ With_hash.t)
                  in
                  let valid_against_ledger =
                    let new_mask =
                      Ledger.Mask.create ~depth:(Ledger.depth ledger) ()
                    in
                    let l = Ledger.register_mask ledger new_mask in
                    Transaction_snark.For_tests.create_trivial_zkapp_account
                      ~permissions:snapp_permissions ~vk ~ledger:l snapp_pk ;
                    l
                  in
                  let%bind zkapp_command =
                    let zkapp_prover_and_vk =
                      (zkapp_prover, Async.Deferred.return vk)
                    in
                    Transaction_snark.For_tests.update_states
                      ~zkapp_prover_and_vk ~constraint_constants test_spec
                  in
                  let valid_zkapp_command =
                    Or_error.ok_exn
                      (Zkapp_command.Valid.For_tests.to_valid ~failed:false
                         ~find_vk:(find_vk valid_against_ledger)
                         zkapp_command )
                  in
                  ignore
                    (Ledger.unregister_mask_exn valid_against_ledger
                       ~loc:__LOC__ ) ;
                  (*Different key in the staged ledger*)
                  Transaction_snark.For_tests.create_trivial_zkapp_account
                    ~permissions:snapp_permissions ~vk:dummy_vk ~ledger snapp_pk ;
                  let open Async.Deferred.Let_syntax in
                  let sl = ref @@ Sl.create_exn ~constraint_constants ~ledger in
                  let global_slot =
                    Mina_numbers.Global_slot_since_genesis.of_int global_slot
                  in
                  let failed_zkapp_command =
                    Or_error.ok_exn
                      (Zkapp_command.Valid.For_tests.to_valid ~failed:true
                         ~find_vk:(find_vk ledger) zkapp_command )
                  in
                  let current_state, current_state_view =
                    dummy_state_and_view ~global_slot ()
                  in
                  let state_and_body_hash =
                    let state_hashes =
                      Mina_state.Protocol_state.hashes current_state
                    in
                    ( state_hashes.state_hash
                    , state_hashes.state_body_hash |> Option.value_exn )
                  in
                  let%bind _proof, diff =
                    create_and_apply ~global_slot ~state_and_body_hash
                      ~protocol_state_view:current_state_view ~signature_kind sl
                      (Sequence.singleton
                         (User_command.Zkapp_command failed_zkapp_command) )
                      stmt_to_work_one_prover
                  in
                  let command =
                    Staged_ledger_diff.commands diff |> List.hd_exn
                  in
                  (*Zkapp_command with incompatible vk is added with failed status*)
                  ( match command.status with
                  | Failed failure_tbl ->
                      let failures = List.concat failure_tbl in
                      assert (not (List.is_empty failures)) ;
                      let failed_as_expected =
                        List.fold failures ~init:false ~f:(fun acc f ->
                            acc
                            || Mina_base.Transaction_status.Failure.(
                                 equal Unexpected_verification_key_hash f) )
                      in
                      assert failed_as_expected
                  | Applied ->
                      failwith
                        "expected zkapp command to fail due to vk mismatch" ) ;
                  (*Update the account to have correct vk*)
                  let loc =
                    Option.value_exn
                      (Ledger.location_of_account ledger snapp_account_id)
                  in
                  let account = Option.value_exn (Ledger.get ledger loc) in
                  Ledger.set ledger loc
                    { account with
                      zkapp =
                        Some
                          { (Option.value_exn account.zkapp) with
                            verification_key = Some vk
                          }
                    } ;
                  let sl = ref @@ Sl.create_exn ~constraint_constants ~ledger in
                  let%bind _proof, diff =
                    create_and_apply sl ~global_slot ~state_and_body_hash
                      ~protocol_state_view:current_state_view ~signature_kind
                      (Sequence.singleton
                         (User_command.Zkapp_command valid_zkapp_command) )
                      stmt_to_work_one_prover
                  in
                  let commands = Staged_ledger_diff.commands diff in
                  assert (List.length commands = 1) ;
                  match List.hd_exn commands with
                  | { With_status.data = Zkapp_command _ps; status = Applied }
                    ->
                      return ()
                  | { With_status.data = Zkapp_command _ps
                    ; status = Failed tbl
                    } ->
                      failwith
                        (sprintf "Zkapp_command application failed %s"
                           ( Transaction_status.Failure.Collection.to_yojson tbl
                           |> Yojson.Safe.to_string ) )
                  | _ ->
                      failwith "expecting zkapp_command transaction" ) ) )

    let%test_unit "Invalid account_update_hash would be rejected" =
      let signature_kind = Mina_signature_kind.Testnet in
      let open Transaction_snark.For_tests in
      Quickcheck.test ~trials:1 gen_spec_keypair_and_global_slot
        ~f:(fun ({ init_ledger; specs }, zkapp_account_keypair, global_slot) ->
          let fee = Fee.of_nanomina_int_exn 1_000_000 in
          let fee_payer = (List.hd_exn specs).sender in
          let memo = Signed_command_memo.dummy in
          let spec : Single_account_update_spec.t =
            { fee_payer
            ; fee
            ; zkapp_account_keypair
            ; memo
            ; update =
                { Account_update.Update.dummy with zkapp_uri = Set "abc" }
            ; call_data = Snark_params.Tick.Field.zero
            ; events = []
            ; actions = []
            }
          in
          Ledger.with_ledger ~depth:constraint_constants.ledger_depth
            ~f:(fun ledger ->
              Async.Thread_safe.block_on_async_exn (fun () ->
                  let zkapp_account_pk =
                    Signature_lib.Public_key.compress
                      zkapp_account_keypair.public_key
                  in
                  let zkapp_prover_and_vk =
                    (zkapp_prover, Async.Deferred.return vk)
                  in
                  let%bind zkapp_command =
                    single_account_update ~zkapp_prover_and_vk
                      ~constraint_constants ~signature_kind spec
                  in
                  Mina_transaction_logic.For_tests.Init_ledger.init
                    (module Ledger.Ledger_inner)
                    init_ledger ledger ;
                  Transaction_snark.For_tests.create_trivial_zkapp_account
                    ~permissions:
                      { Permissions.Account.user_default with
                        set_zkapp_uri = Proof
                      }
                    ~vk ~ledger zkapp_account_pk ;
                  let invalid_zkapp_command =
                    Or_error.ok_exn
                      (Zkapp_command.Valid.For_tests.to_valid ~failed:false
                         ~find_vk:(find_vk ledger) zkapp_command )
                  in
                  let sl = ref @@ Sl.create_exn ~constraint_constants ~ledger in
                  let global_slot =
                    Mina_numbers.Global_slot_since_genesis.of_int global_slot
                  in
                  let current_state, current_state_view =
                    dummy_state_and_view ~global_slot ()
                  in
                  let state_and_body_hash =
                    let state_hashes =
                      Mina_state.Protocol_state.hashes current_state
                    in
                    ( state_hashes.state_hash
                    , state_hashes.state_body_hash |> Option.value_exn )
                  in
                  match
                    Sl.create_diff ~constraint_constants ~global_slot !sl
                      ~logger ~current_state_view
                      ~transactions_by_fee:
                        (Sequence.singleton
                           (User_command.Zkapp_command invalid_zkapp_command) )
                      ~get_completed_work:
                        (stmt_to_work_zero_fee ~prover:self_pk)
                      ~coinbase_receiver ~supercharge_coinbase:false
                      ~zkapp_cmd_limit:None
                  with
                  | Error e ->
                      Error.raise (Pre_diff_info.Error.to_error e)
                  | Ok (diff, _invalid_txns) -> (
                      assert (
                        List.length
                          (Staged_ledger_diff.With_valid_signatures_and_proofs
                           .commands diff )
                        = 1 ) ;

                      let%bind verifier_full =
                        Verifier.For_tests.commands_only ~constraint_constants
                          ~logger ~proof_level:Full ()
                      in
                      match%map
                        Sl.apply ~snarked_up_to_height:Mina_numbers.Length.zero
                          ~constraint_constants ~global_slot !sl
                          (Staged_ledger_diff.forget diff)
                          ~get_completed_work:(Fn.const None) ~logger
                          ~verifier:verifier_full ~current_state_view
                          ~state_and_body_hash ~coinbase_receiver
                          ~supercharge_coinbase:false ~zkapp_cmd_limit_hardcap
                          ~signature_kind
                      with
                      | Ok _ ->
                          failwith "invalid block should be rejected"
                      | Error e ->
                          if
                            String.is_substring
                              (Staged_ledger_error.to_string e)
                              ~substring:"batch verification failed"
                          then ()
                          else
                            failwith
                              "block should be rejected because batch \
                               verification failed" ) ) ) )
  end )
