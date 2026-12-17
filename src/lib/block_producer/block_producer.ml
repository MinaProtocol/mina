open Core
open Async
open Pipe_lib
open Mina_base
open Mina_transaction
open Mina_state
open Mina_block

module type CONTEXT = sig
  val logger : Logger.t

  val precomputed_values : Precomputed_values.t

  val constraint_constants : Genesis_constants.Constraint_constants.t

  val consensus_constants : Consensus.Constants.t

  val commit_id : string

  val zkapp_cmd_limit : int option ref

  val vrf_poll_interval : Time.Span.t

  val proof_cache_db : Proof_cache_tag.cache_db

  val signature_kind : Mina_signature_kind.t
end

type Structured_log_events.t += Block_produced
  [@@deriving register_event { msg = "Successfully produced a new block" }]

module Singleton_supervisor : sig
  type ('data, 'a) t

  val create :
    task:(unit Ivar.t -> 'data -> ('a, unit) Interruptible.t) -> ('data, 'a) t

  val cancel : (_, _) t -> unit

  val dispatch : ('data, 'a) t -> 'data -> ('a, unit) Interruptible.t
end = struct
  type ('data, 'a) t =
    { mutable task : (unit Ivar.t * ('a, unit) Interruptible.t) option
    ; f : unit Ivar.t -> 'data -> ('a, unit) Interruptible.t
    }

  let create ~task = { task = None; f = task }

  let cancel t =
    match t.task with
    | Some (ivar, _) ->
        if Ivar.is_full ivar then
          [%log' error (Logger.create ())] "Ivar.fill bug is here!" ;
        Ivar.fill ivar () ;
        t.task <- None
    | None ->
        ()

  let dispatch t data =
    cancel t ;
    let ivar = Ivar.create () in
    let interruptible =
      let open Interruptible.Let_syntax in
      t.f ivar data
      >>| fun x ->
      t.task <- None ;
      x
    in
    t.task <- Some (ivar, interruptible) ;
    interruptible
end

let time_to_ms = Fn.compose Block_time.Span.to_ms Block_time.to_span_since_epoch

let time_of_ms = Fn.compose Block_time.of_span_since_epoch Block_time.Span.of_ms

let span_metadata span =
  ("time", `Int (Block_time.Span.to_ms span |> Int64.to_int_exn))

let lift_sync f =
  Interruptible.uninterruptible
    (Deferred.create (fun ivar ->
         if Ivar.is_full ivar then
           [%log' error (Logger.create ())] "Ivar.fill bug is here!" ;
         Ivar.fill ivar (f ()) ) )

let abort_production () =
  Interruptible.lift (Deferred.never ()) (Deferred.return ())

let cancellable_from_here ivar =
  Interruptible.lift (Deferred.return ()) (Ivar.read ivar)

module Singleton_scheduler : sig
  type t

  val create : Block_time.Controller.t -> t

  (** If you reschedule when already scheduled, take the min of the two schedulings *)
  val schedule : t -> Block_time.t -> f:(unit -> unit) -> unit
end = struct
  type t =
    { mutable timeout : unit Block_time.Timeout.t option
    ; time_controller : Block_time.Controller.t
    }

  let create time_controller = { time_controller; timeout = None }

  let cancel t =
    match t.timeout with
    | Some timeout ->
        Block_time.Timeout.cancel t.time_controller timeout () ;
        t.timeout <- None
    | None ->
        ()

  let schedule t time ~f =
    let remaining_time =
      Option.map t.timeout ~f:Block_time.Timeout.remaining_time
    in
    cancel t ;
    let span_till_time =
      Block_time.diff time (Block_time.now t.time_controller)
    in
    let wait_span =
      match remaining_time with
      | Some remaining
        when Block_time.Span.(remaining > Block_time.Span.of_ms Int64.zero) ->
          let min a b = if Block_time.Span.(a < b) then a else b in
          min remaining span_till_time
      | None | Some _ ->
          span_till_time
    in
    let timeout =
      Block_time.Timeout.create t.time_controller wait_span ~f:(fun _ ->
          t.timeout <- None ;
          f () )
    in
    t.timeout <- Some timeout
end

(** Sends an error to the reporting service containing as many failed transactions as we can fit. *)
let report_transaction_inclusion_failures ~commit_id ~logger failed_txns =
  let num_failures = List.length failed_txns in
  let count_size = Fn.compose String.length Yojson.Safe.to_string in
  let wrap_error failed_txns_json =
    `Assoc
      [ ( "message"
        , `String
            "Some transactions failed to apply to the ledger when creating the \
             staged ledger diff" )
      ; ("num_failures", `Int num_failures)
      ; ("sampled_failures", failed_txns_json)
      ]
  in
  let rec generate_errors failures available_bytes =
    if available_bytes <= 0 then []
    else
      match failures with
      | [] ->
          []
      | (txn, error) :: remaining_failures ->
          let element =
            `Assoc
              [ ("transaction", User_command.Valid.to_yojson txn)
              ; ("error", Error_json.error_to_yojson error)
              ]
          in
          let element_size = count_size element in
          (* subtract an additional byte for each element here to account for commas *)
          element
          :: generate_errors remaining_failures
               (available_bytes - element_size - 1)
  in
  Node_error_service.send_dynamic_report ~commit_id ~logger
    ~generate_error:(fun available_bytes ->
      (* subtract 2 bytes to account for empty string *)
      let base_error_size = count_size (wrap_error (`String "")) - 2 in
      (* subtract 2 bytes to account for list brackets that wrap failed_txns *)
      let leftover_bytes = available_bytes - base_error_size - 2 in
      wrap_error (`List (generate_errors failed_txns leftover_bytes)) )

let enforce_block_reward_threshold ~logger ~constraint_constants
    ~supercharge_coinbase ~threshold diff =
  let net_return =
    Option.value ~default:Currency.Amount.zero
      (Staged_ledger_diff.net_return ~constraint_constants ~supercharge_coinbase
         (Staged_ledger_diff.forget diff) )
  in
  if Currency.Amount.(net_return >= threshold) then diff
  else (
    [%log info]
      "Block reward $reward is less than the min-block-reward $threshold, \
       creating empty block"
      ~metadata:
        [ ("threshold", Currency.Amount.to_yojson threshold)
        ; ("reward", Currency.Amount.to_yojson net_return)
        ] ;
    Staged_ledger_diff.With_valid_signatures_and_proofs.empty_diff )

let%test_module "enforce_block_reward_threshold" =
  ( module struct
    module Quickcheck = Core.Quickcheck
    module Amount = Currency.Amount
    module Fee = Currency.Fee
    module Diff = Staged_ledger_diff.With_valid_signatures_and_proofs

    let logger = Logger.null ()

    let constraint_constants =
      Genesis_constants.For_unit_tests.Constraint_constants.t

    let keypair =
      Quickcheck.random_value ~seed:(`Deterministic "fee payer")
        Signature_lib.Keypair.gen

    let prover =
      Quickcheck.random_value ~seed:(`Deterministic "prover")
        Signature_lib.Public_key.Compressed.gen

    let work ~fee : Transaction_snark_work.Checked.t =
      let statements =
        Quickcheck.random_value ~seed:(`Deterministic "statements")
          Transaction_snark_work.Statement.gen
      in
      Transaction_snark_work.Checked.create_unsafe
        { fee
        ; proofs =
            One_or_two.map statements ~f:(fun statement ->
                Ledger_proof.For_tests.Cached.mk_dummy_proof ~statement ~fee
                  ~prover )
        ; prover
        }

    let payment ~fee : User_command.Valid.t With_status.t =
      let fee_payer_pk = Signature_lib.Public_key.compress keypair.public_key in
      let payload =
        Signed_command.Payload.create ~fee ~fee_payer_pk
          ~nonce:Account.Nonce.zero ~memo:Signed_command_memo.dummy
          ~valid_until:None
          ~body:(Payment { receiver_pk = fee_payer_pk; amount = Amount.zero })
      in
      { data =
          Signed_command
            (Signed_command.sign ~signature_kind:Testnet keypair payload)
      ; status = Applied
      }

    let diff ~command_fees ~work_fees : Diff.t =
      { diff =
          ( { completed_works = List.map work_fees ~f:(fun fee -> work ~fee)
            ; commands = List.map command_fees ~f:(fun fee -> payment ~fee)
            ; coinbase = One None
            ; internal_command_statuses = []
            }
          , None )
      }

    let mina = Fee.of_mina_int_exn

    let outcome ?(constraint_constants = constraint_constants)
        ?(supercharge_coinbase = false) ~threshold diff =
      let result =
        enforce_block_reward_threshold ~logger ~constraint_constants
          ~supercharge_coinbase ~threshold diff
      in
      if phys_equal result diff then `Kept
      else if phys_equal result Diff.empty_diff then `Emptied
      else failwith "expected the diff to be kept or replaced by empty_diff"

    let just_above amount =
      Amount.(amount + of_nanomina_int_exn 1) |> Option.value_exn

    let%test "a block whose reward meets the threshold is kept" =
      let diff = diff ~command_fees:[ mina 1 ] ~work_fees:[] in
      Poly.equal (outcome ~threshold:(Amount.of_mina_int_exn 21) diff) `Kept

    let%test "a block whose reward falls short of the threshold is emptied" =
      let diff = diff ~command_fees:[ mina 1 ] ~work_fees:[] in
      Poly.equal
        (outcome ~threshold:(just_above (Amount.of_mina_int_exn 21)) diff)
        `Emptied

    let%test_unit "the empty block that replaces it earns no reward" =
      let { Diff.diff = first, second } = Diff.empty_diff in
      assert (List.is_empty first.completed_works) ;
      assert (List.is_empty first.commands) ;
      assert (Poly.equal first.coinbase Staged_ledger_diff.At_most_two.Zero) ;
      assert (Option.is_none second) ;
      [%test_eq: Amount.t option]
        (Staged_ledger_diff.net_return ~constraint_constants
           ~supercharge_coinbase:false
           (Staged_ledger_diff.forget Diff.empty_diff) )
        (Some Amount.zero)

    let%test "snark work fees count against transaction fees and the coinbase" =
      (* 20 coinbase + 5 fees - (15 + 1) snark work = 9 *)
      let diff = diff ~command_fees:[ mina 5 ] ~work_fees:[ mina 15; mina 1 ] in
      Poly.equal (outcome ~threshold:(Amount.of_mina_int_exn 9) diff) `Kept
      && Poly.equal
           (outcome ~threshold:(just_above (Amount.of_mina_int_exn 9)) diff)
           `Emptied

    let%test "expensive snark work can empty a block whose coinbase alone \
              meets the threshold" =
      (* 20 coinbase - 15 snark work = 5 *)
      let diff = diff ~command_fees:[] ~work_fees:[ mina 15 ] in
      Poly.equal (outcome ~threshold:(Amount.of_mina_int_exn 10) diff) `Emptied

    let%test "a supercharged coinbase counts in full" =
      let constraint_constants =
        { constraint_constants with supercharged_coinbase_factor = 2 }
      in
      let diff = diff ~command_fees:[] ~work_fees:[] in
      let threshold = Amount.of_mina_int_exn 30 in
      Poly.equal
        (outcome ~constraint_constants ~supercharge_coinbase:false ~threshold
           diff )
        `Emptied
      && Poly.equal
           (outcome ~constraint_constants ~supercharge_coinbase:true ~threshold
              diff )
           `Kept

    let%test "a reward that cannot be computed counts as zero" =
      (* 20 coinbase - 25 snark work underflows *)
      let diff = diff ~command_fees:[] ~work_fees:[ mina 25 ] in
      Poly.equal
        (outcome ~threshold:(Amount.of_nanomina_int_exn 1) diff)
        `Emptied
  end )

let select_staged_ledger_diff ~commit_id ~logger ~constraint_constants
    ~staged_ledger ~global_slot_since_hard_fork ~global_slot ~coinbase_receiver
    ~previous_state_view ~transactions ~get_completed_work ~log_block_creation
    ~supercharge_coinbase ~zkapp_cmd_limit ~block_reward_threshold ~slot_tx_end
    =
  match slot_tx_end with
  | Some slot_tx_end
    when Mina_numbers.Global_slot_since_hard_fork.(
           global_slot_since_hard_fork >= slot_tx_end) ->
      [%log info] "Reached slot_tx_end $slot_tx_end, producing empty block"
        ~metadata:
          [ ( "slot_tx_end"
            , Mina_numbers.Global_slot_since_hard_fork.to_yojson slot_tx_end )
          ] ;
      Result.return
        Staged_ledger_diff.With_valid_signatures_and_proofs.empty_diff
  | Some _ | None ->
      O1trace.sync_thread "create_staged_ledger_diff" (fun () ->
          [%log internal] "Create_staged_ledger_diff" ;
          (* TODO: handle transaction inclusion failures here *)
          let diff_result =
            Staged_ledger.create_diff ~constraint_constants ~global_slot
              staged_ledger ~coinbase_receiver ~logger
              ~current_state_view:previous_state_view
              ~transactions_by_fee:transactions ~get_completed_work
              ~log_block_creation ~supercharge_coinbase ~zkapp_cmd_limit
            |> Result.map ~f:(fun (diff, failed_txns) ->
                   if not (List.is_empty failed_txns) then
                     don't_wait_for
                       (report_transaction_inclusion_failures ~logger ~commit_id
                          failed_txns ) ;
                   diff )
            |> Result.map_error ~f:(fun err ->
                   Staged_ledger.Staged_ledger_error.Pre_diff err )
          in
          [%log internal] "Create_staged_ledger_diff_done" ;
          match (diff_result, block_reward_threshold) with
          | Ok diff, Some threshold ->
              Ok
                (enforce_block_reward_threshold ~logger ~constraint_constants
                   ~supercharge_coinbase ~threshold diff )
          | _ ->
              diff_result )

type applied_staged_ledger_diff =
  { staged_ledger_hash : Staged_ledger_hash.t
  ; staged_total_supply : Currency.Amount.t
  ; pending_coinbase_stack_index : Mina_numbers.Index.t
  ; ledger_proof : Ledger_proof.Cached.t option
  ; pending_coinbase_update : Pending_coinbase.Update.t
  }

let apply_staged_ledger_diff ~logger ~constraint_constants ~staged_ledger
    ~global_slot ~previous_state_view ~state_and_body_hash ~coinbase_receiver
    ~supercharge_coinbase ~zkapp_cmd_limit_hardcap ~signature_kind
    ~snarked_up_to_height diff =
  match%map
    Staged_ledger.apply_diff_unchecked staged_ledger ~constraint_constants
      ~global_slot diff ~logger ~current_state_view:previous_state_view
      ~state_and_body_hash ~coinbase_receiver ~supercharge_coinbase
      ~zkapp_cmd_limit_hardcap ~signature_kind ~snarked_up_to_height
  with
  | Ok
      ( `Ledger_proof ledger_proof_opt
      , `Staged_ledger transitioned_staged_ledger
      , `Accounts_created _
      , `Pending_coinbase_update (_advance, pending_coinbase_update)
      , `Staged_total_supply staged_total_supply ) ->
      [%log internal] "Hash_new_staged_ledger" ;
      let staged_ledger_hash = Staged_ledger.hash transitioned_staged_ledger in
      [%log internal] "Hash_new_staged_ledger_done" ;
      (*staged_ledger remains unchanged and transitioned_staged_ledger is discarded because the external transtion created out of this diff will be applied in Transition_frontier*)
      ignore
      @@ Mina_ledger.Ledger.unregister_mask_exn ~loc:__LOC__
           (Staged_ledger.ledger transitioned_staged_ledger) ;
      let pending_coinbase_stack_index =
        Staged_ledger.pending_coinbase_collection transitioned_staged_ledger
        |> Pending_coinbase.current_index
      in
      Some
        { staged_ledger_hash
        ; staged_total_supply
        ; pending_coinbase_stack_index
        ; ledger_proof = ledger_proof_opt
        ; pending_coinbase_update
        }
  | Error (Staged_ledger.Staged_ledger_error.Unexpected e) ->
      [%log error] "Failed to apply the diff: $error"
        ~metadata:[ ("error", Error_json.error_to_yojson e) ] ;
      None
  | Error e ->
      [%log error]
        ~metadata:
          [ ("error", `String (Staged_ledger.Staged_ledger_error.to_string e))
          ; ( "diff"
            , Staged_ledger_diff.Stable.Latest.to_yojson
              @@ Staged_ledger_diff.read_all_proofs_from_disk
              @@ Staged_ledger_diff.forget diff )
          ]
        "Error applying the diff $diff: $error" ;
      None

let next_ledger_proof_statement ~previous_protocol_state ledger_proof_opt =
  match ledger_proof_opt with
  | Some proof ->
      Ledger_proof.Cached.statement proof
  | None ->
      let state = previous_protocol_state |> Protocol_state.blockchain_state in
      Blockchain_state.ledger_proof_statement state

(* The total currency only moves when a proof is emitted;
   otherwise it stays where consensus already has it. *)
let total_currency_of_ledger_proof ~previous_protocol_state ledger_proof_opt =
  Option.value_map ledger_proof_opt
    ~f:(fun proof -> (Ledger_proof.Cached.statement proof).target.total_currency)
    ~default:
      (Consensus.Data.Consensus_state.total_currency
         (Protocol_state.consensus_state previous_protocol_state) )

let create_internal_transition ~(block_data : Consensus.Data.Block_data.t)
    ~protocol_state ~consensus_transition_data ~pending_coinbase_update ~diff
    ~ledger_proof_opt =
  let snark_transition =
    O1trace.sync_thread "generate_snark_transition" (fun () ->
        Snark_transition.create_value
          ~blockchain_state:(Protocol_state.blockchain_state protocol_state)
          ~consensus_transition:consensus_transition_data
          ~pending_coinbase_update () )
  in
  O1trace.sync_thread "generate_internal_transition" (fun () ->
      Internal_transition.create ~snark_transition
        ~prover_state:(Consensus.Data.Block_data.prover_state block_data)
        ~staged_ledger_diff:(Staged_ledger_diff.forget diff)
        ~ledger_proof:
          (Option.map ledger_proof_opt ~f:(fun proof ->
               Ledger_proof.Cached.read_proof_from_disk proof ) ) )

let generate_next_state ~commit_id ~zkapp_cmd_limit ~constraint_constants
    ~previous_protocol_state ~time_controller ~staged_ledger ~transactions
    ~get_completed_work ~logger ~(block_data : Consensus.Data.Block_data.t)
    ~winner_pk ~scheduled_time ~log_block_creation ~block_reward_threshold
    ~zkapp_cmd_limit_hardcap ~slot_tx_end ~slot_chain_end ~signature_kind =
  let open Interruptible.Let_syntax in
  let global_slot_since_hard_fork =
    Consensus.Data.Block_data.global_slot block_data
  in
  match slot_chain_end with
  | Some slot_chain_end
    when Mina_numbers.Global_slot_since_hard_fork.(
           global_slot_since_hard_fork >= slot_chain_end) ->
      [%log info] "Reached slot_chain_end $slot_chain_end, not producing blocks"
        ~metadata:
          [ ( "slot_chain_end"
            , Mina_numbers.Global_slot_since_hard_fork.to_yojson slot_chain_end
            )
          ] ;
      Interruptible.return None
  | None | Some _ -> (
      let previous_protocol_state_body_hash =
        Protocol_state.body previous_protocol_state |> Protocol_state.Body.hash
      in
      let previous_protocol_state_hash =
        (Protocol_state.hashes_with_body
           ~body_hash:previous_protocol_state_body_hash previous_protocol_state )
          .state_hash
      in
      let previous_state_view =
        Protocol_state.body previous_protocol_state
        |> Mina_state.Protocol_state.Body.view
      in
      let global_slot =
        Consensus.Data.Block_data.global_slot_since_genesis block_data
      in
      let supercharge_coinbase =
        let epoch_ledger = Consensus.Data.Block_data.epoch_ledger block_data in
        Staged_ledger.can_apply_supercharged_coinbase_exn ~winner:winner_pk
          ~epoch_ledger ~global_slot
      in
      let%bind res =
        Interruptible.uninterruptible
          (let open Deferred.Let_syntax in
          let coinbase_receiver =
            Consensus.Data.Block_data.coinbase_receiver block_data
          in
          let diff =
            select_staged_ledger_diff ~commit_id ~logger ~constraint_constants
              ~staged_ledger ~global_slot_since_hard_fork ~global_slot
              ~coinbase_receiver ~previous_state_view ~transactions
              ~get_completed_work ~log_block_creation ~supercharge_coinbase
              ~zkapp_cmd_limit ~block_reward_threshold ~slot_tx_end
          in
          [%log internal] "Apply_staged_ledger_diff" ;
          match diff with
          | Error e ->
              [%log error] "Error building the diff: $error"
                ~metadata:
                  [ ( "error"
                    , `String (Staged_ledger.Staged_ledger_error.to_string e) )
                  ] ;
              return None
          | Ok diff ->
              let%map applied =
                apply_staged_ledger_diff ~logger ~constraint_constants
                  ~staged_ledger ~global_slot ~previous_state_view
                  ~state_and_body_hash:
                    ( previous_protocol_state_hash
                    , previous_protocol_state_body_hash )
                  ~coinbase_receiver ~supercharge_coinbase
                  ~zkapp_cmd_limit_hardcap ~signature_kind
                  ~snarked_up_to_height:
                    (Blockchain_state.blockchain_snarked_up_to_height
                       (Protocol_state.blockchain_state previous_protocol_state) )
                  diff
              in
              Option.map applied ~f:(fun applied -> (diff, applied)))
      in
      [%log internal] "Apply_staged_ledger_diff_done" ;
      match res with
      | None ->
          Interruptible.return None
      | Some
          ( diff
          , { staged_ledger_hash = next_staged_ledger_hash
            ; staged_total_supply
            ; pending_coinbase_stack_index
            ; ledger_proof = ledger_proof_opt
            ; pending_coinbase_update
            } ) ->
          let diff_unwrapped =
            Staged_ledger_diff.read_all_proofs_from_disk
            @@ Staged_ledger_diff.forget diff
          in
          let%bind protocol_state, consensus_transition_data =
            lift_sync (fun () ->
                let previous_ledger_hash =
                  previous_protocol_state |> Protocol_state.blockchain_state
                  |> Blockchain_state.snarked_ledger_hash
                in
                let ledger_proof_statement =
                  next_ledger_proof_statement ~previous_protocol_state
                    ledger_proof_opt
                in
                let genesis_ledger_hash =
                  previous_protocol_state |> Protocol_state.blockchain_state
                  |> Blockchain_state.genesis_ledger_hash
                in
                let total_currency =
                  total_currency_of_ledger_proof ~previous_protocol_state
                    ledger_proof_opt
                in
                let body_reference =
                  Staged_ledger_diff.Body.compute_reference
                    ~tag:Mina_net2.Bitswap_tag.(to_enum Body)
                    (Body.Stable.Latest.create diff_unwrapped)
                in
                let blockchain_state =
                  (* We use the time of the beginning of the slot because if things
                     are slower than expected, we may have entered the next slot and
                     putting the **current** timestamp rather than the expected one
                     will screw things up.

                     [generate_transition] will log an error if the [current_time]
                     has a different slot from the [scheduled_time]
                  *)
                  Blockchain_state.create_value ~timestamp:scheduled_time
                    ~genesis_ledger_hash
                    ~staged_ledger_hash:next_staged_ledger_hash
                    ~staged_total_supply ~pending_coinbase_stack_index
                    ~body_reference ~ledger_proof_statement
                in
                let current_time =
                  Block_time.now time_controller
                  |> Block_time.to_span_since_epoch |> Block_time.Span.to_ms
                in
                O1trace.sync_thread "generate_consensus_transition" (fun () ->
                    Consensus_state_hooks.generate_transition
                      ~previous_protocol_state ~blockchain_state ~current_time
                      ~block_data ~supercharge_coinbase
                      ~snarked_ledger_hash:previous_ledger_hash
                      ~genesis_ledger_hash ~total_currency ~logger
                      ~constraint_constants ) )
          in
          lift_sync (fun () ->
              let internal_transition =
                create_internal_transition ~block_data ~protocol_state
                  ~consensus_transition_data ~pending_coinbase_update ~diff
                  ~ledger_proof_opt
              in
              let witness =
                { Pending_coinbase_witness.pending_coinbases =
                    Staged_ledger.pending_coinbase_collection staged_ledger
                }
              in
              Some (protocol_state, internal_transition, witness) ) )

let handle_block_production_errors ~logger ~rejected_blocks_logger
    ~time_taken:span ~previous_protocol_state ~protocol_state x =
  let transition_error_msg_prefix = "Validation failed: " in
  let transition_reason_for_failure =
    " One possible reason could be a ledger-catchup is triggered before we \
     produce a proof for the produced transition."
  in
  let exn_breadcrumb err =
    Error.tag err ~tag:"Error building breadcrumb from produced transition"
    |> Error.raise
  in
  let time_metadata = span_metadata span in
  let state_metadata =
    ("protocol_state", Protocol_state.Value.to_yojson protocol_state)
  in
  match x with
  | Ok x ->
      return x
  | Error
      (`Prover_error
        ( err
        , ( previous_protocol_state_proof
          , _internal_transition
          , pending_coinbase_witness ) ) ) ->
      let msg : (_, unit, string, unit) format4 =
        "Prover failed to prove freshly generated transition: $error"
      in
      let metadata =
        [ ("error", Error_json.error_to_yojson err)
        ; ("prev_state", Protocol_state.value_to_yojson previous_protocol_state)
        ; ("prev_state_proof", Proof.to_yojson previous_protocol_state_proof)
        ; ("next_state", Protocol_state.value_to_yojson protocol_state)
          (* Commented out because for large blocks it's an oversized log *)
          (* ; ( "internal_transition"
             , Internal_transition.to_yojson internal_transition ) *)
        ; ( "pending_coinbase_witness"
          , Pending_coinbase_witness.to_yojson pending_coinbase_witness )
        ; time_metadata
        ]
      in
      [%log error] ~metadata msg ;
      [%log' debug rejected_blocks_logger] ~metadata msg ;
      return ()
  | Error `Invalid_genesis_protocol_state ->
      let state_yojson =
        Fn.compose State_hash.to_yojson Protocol_state.genesis_state_hash
      in
      let msg : (_, unit, string, unit) format4 =
        "Produced transition has invalid genesis state hash"
      in
      let metadata =
        [ ("expected", state_yojson previous_protocol_state)
        ; ("got", state_yojson protocol_state)
        ]
      in
      [%log warn] ~metadata msg ;
      [%log' debug rejected_blocks_logger]
        ~metadata:([ time_metadata; state_metadata ] @ metadata)
        msg ;
      return ()
  | Error `Already_in_frontier ->
      let metadata = [ time_metadata; state_metadata ] in
      [%log error] ~metadata "%sproduced transition is already in frontier"
        transition_error_msg_prefix ;
      [%log' debug rejected_blocks_logger]
        ~metadata "%sproduced transition is already in frontier"
        transition_error_msg_prefix ;
      return ()
  | Error `Not_selected_over_frontier_root ->
      let metadata = [ time_metadata; state_metadata ] in
      [%log warn] ~metadata
        "%sproduced transition is not selected over the root of transition \
         frontier.%s"
        transition_error_msg_prefix transition_reason_for_failure ;
      [%log' debug rejected_blocks_logger]
        ~metadata
        "%sproduced transition is not selected over the root of transition \
         frontier.%s"
        transition_error_msg_prefix transition_reason_for_failure ;
      return ()
  | Error `Parent_missing_from_frontier ->
      let metadata = [ time_metadata; state_metadata ] in
      [%log warn] ~metadata
        "%sparent of produced transition is missing from the frontier.%s"
        transition_error_msg_prefix transition_reason_for_failure ;
      [%log' debug rejected_blocks_logger]
        ~metadata
        "%sparent of produced transition is missing from the frontier.%s"
        transition_error_msg_prefix transition_reason_for_failure ;
      return ()
  | Error (`Fatal_error e) ->
      let msg : (_, unit, string, unit) format4 =
        "Unable to build breadcrumb from produced transition: an exception was \
         raised: $error"
      in
      let metadata =
        [ ("error", Error_json.error_to_yojson (Error.of_exn e)) ]
      in
      [%log error] ~metadata msg ;
      [%log' debug rejected_blocks_logger]
        ~metadata:([ time_metadata; state_metadata ] @ metadata)
        msg ;
      return ()
  | Error (`Invalid_staged_ledger_hash e) ->
      exn_breadcrumb (Error.tag ~tag:"Invalid staged ledger hash" e)
  | Error (`Invalid_staged_ledger_diff (e, staged_ledger_diff)) ->
      let msg : (_, unit, string, unit) format4 =
        "Unable to build breadcrumb from produced transition due to invalid \
         staged ledger diff: $error"
      in
      let metadata =
        [ ("error", Error_json.error_to_yojson e)
        ; ("diff", Staged_ledger_diff.Stable.Latest.to_yojson staged_ledger_diff)
        ]
      in
      [%log error] ~metadata msg ;
      [%log' debug rejected_blocks_logger]
        ~metadata:([ time_metadata; state_metadata ] @ metadata)
        msg ;
      return ()

let time ~logger ~time_controller label f =
  let open Deferred.Result.Let_syntax in
  let t0 = Block_time.now time_controller in
  let%map x = f () in
  let span = Block_time.diff (Block_time.now time_controller) t0 in
  [%log info] ~metadata:[ span_metadata span ] !"%s: $time %!" label ;
  x

let retry ?(max = 3) ~logger ~error_message f =
  let rec go n =
    if n >= max then failwith error_message
    else
      match%bind f () with
      | Error e ->
          [%log error] "%s : $error. Trying again" error_message
            ~metadata:[ ("error", `String (Error.to_string_hum e)) ] ;
          go (n + 1)
      | Ok res ->
          return res
  in
  go 0

module Vrf_evaluation_state = struct
  type status =
    | At of Mina_numbers.Global_slot_since_hard_fork.t
    | Start
    | Completed

  type t =
    { queue : Consensus.Data.Slot_won.t Queue.t
    ; mutable vrf_evaluator_status : status
    }

  let poll_vrf_evaluator ~logger vrf_evaluator =
    let f () =
      O1trace.thread "query_vrf_evaluator" (fun () ->
          Vrf_evaluator.slots_won_so_far vrf_evaluator )
    in
    retry ~logger ~error_message:"Error fetching slots from the VRF evaluator" f

  let create () = { queue = Core.Queue.create (); vrf_evaluator_status = Start }

  let finished t =
    match t.vrf_evaluator_status with Completed -> true | _ -> false

  let evaluator_status t = t.vrf_evaluator_status

  let update_status t (vrf_status : Vrf_evaluator.Evaluator_status.t) =
    match vrf_status with
    | At global_slot ->
        t.vrf_evaluator_status <- At global_slot
    | Completed ->
        t.vrf_evaluator_status <- Completed

  let poll ~vrf_evaluator ~logger ~vrf_poll_interval t =
    [%log info] "Polling VRF evaluator process" ;
    let%bind vrf_result = poll_vrf_evaluator vrf_evaluator ~logger in
    let%map vrf_result =
      match (vrf_result.evaluator_status, vrf_result.slots_won) with
      | At _, [] ->
          (*try again*)
          let%bind () = Async.after vrf_poll_interval in
          poll_vrf_evaluator vrf_evaluator ~logger
      | _ ->
          return vrf_result
    in
    Queue.enqueue_all t.queue vrf_result.slots_won ;
    update_status t vrf_result.evaluator_status ;
    [%log info]
      !"New global slots won: $slots"
      ~metadata:
        [ ( "slots"
          , `List
              (List.map vrf_result.slots_won ~f:(fun s ->
                   Mina_numbers.Global_slot_since_hard_fork.to_yojson
                     s.global_slot ) ) )
        ]

  let update_epoch_data ~vrf_evaluator ~logger ~epoch_data_for_vrf
      ~vrf_poll_interval t =
    let set_epoch_data () =
      let f () =
        O1trace.thread "set_vrf_evaluator_epoch_state" (fun () ->
            Vrf_evaluator.set_new_epoch_state vrf_evaluator ~epoch_data_for_vrf )
      in
      retry ~logger
        ~error_message:"Error setting epoch state of the VRF evaluator" f
    in
    [%log info] "Sending data for VRF evaluations for epoch $epoch"
      ~metadata:
        [ ("epoch", Mina_numbers.Length.to_yojson epoch_data_for_vrf.epoch) ] ;
    t.vrf_evaluator_status <- Start ;
    let%bind () = set_epoch_data () in
    poll ~logger ~vrf_evaluator ~vrf_poll_interval t
end

let log_bootstrap_mode ~logger () =
  [%log info] "Pausing block production while bootstrapping"

let wait_for_frontier frontier_reader =
  Broadcast_pipe.Reader.iter_until frontier_reader
    ~f:(Fn.compose Deferred.return Option.is_some)

let genesis_breadcrumb_creator ~context:(module Context : CONTEXT) prover =
  let open Context in
  let started = ref false in
  let genesis_breadcrumb_ivar = Ivar.create () in
  fun () ->
    if !started then Ivar.read genesis_breadcrumb_ivar
    else (
      started := true ;
      let max_num_retries = 3 in
      let rec go retries =
        [%log info]
          "Generating genesis proof ($attempts_remaining / $max_attempts)"
          ~metadata:
            [ ("attempts_remaining", `Int retries)
            ; ("max_attempts", `Int max_num_retries)
            ] ;
        match%bind
          Prover.create_genesis_block prover
            (Genesis_proof.to_inputs precomputed_values)
        with
        | Ok res ->
            Ivar.fill genesis_breadcrumb_ivar (Ok res) ;
            return (Ok res)
        | Error err ->
            [%log error] "Failed to generate genesis breadcrumb: $error"
              ~metadata:[ ("error", Error_json.error_to_yojson err) ] ;
            if retries > 0 then go (retries - 1)
            else (
              Ivar.fill genesis_breadcrumb_ivar (Error err) ;
              return (Error err) )
      in
      go max_num_retries )

let assert_selected_over_parent_and_root ~context:(module Context : CONTEXT)
    ~frontier ~previous_transition consensus_state_with_hashes =
  let module Breadcrumb = Transition_frontier.Breadcrumb in
  assert (
    phys_equal
      (Consensus.Hooks.select
         ~context:(module Context)
         ~existing:
           (With_hash.map ~f:Mina_block.consensus_state previous_transition)
         ~candidate:consensus_state_with_hashes )
      `Take
    || failwith
         "newly generated consensus states should be selected over their parent" ) ;
  assert (
    let root_consensus_state_with_hashes =
      Transition_frontier.root frontier
      |> Breadcrumb.consensus_state_with_hashes
    in
    phys_equal
      (Consensus.Hooks.select
         ~context:(module Context)
         ~existing:root_consensus_state_with_hashes
         ~candidate:consensus_state_with_hashes )
      `Take
    || failwith
         "newly generated consensus states should be selected over the tf root" )

let validate_produced_block ~context:(module Context : CONTEXT) ~frontier
    ~previous_protocol_state ~previous_state_hash ~protocol_state_hashes ~header
    ~body =
  let module Breadcrumb = Transition_frontier.Breadcrumb in
  let open Result.Let_syntax in
  Validation.wrap_header
    { With_hash.hash = protocol_state_hashes; data = header }
  |> Validation.skip_delta_block_chain_validation
       `This_block_was_not_received_via_gossip
  |> Validation.skip_time_received_validation
       `This_block_was_not_received_via_gossip
  |> Fn.flip Validation.with_body body
  |> Validation.skip_protocol_versions_validation
       `This_block_has_valid_protocol_versions
  |> Validation.validate_genesis_protocol_state_block
       ~genesis_state_hash:
         (Protocol_state.genesis_state_hash
            ~state_hash:(Some previous_state_hash) previous_protocol_state )
  >>| Validation.skip_proof_validation `This_block_was_generated_internally
  >>= Validation.validate_frontier_dependencies ~to_header:Mina_block.header
        ~context:(module Context)
        ~root_consensus_state:
          ( Transition_frontier.root frontier
          |> Breadcrumb.consensus_state_with_hashes )
        ~is_block_in_frontier:
          (Fn.compose Option.is_some (Transition_frontier.find frontier))

let wait_for_frontier_inclusion ~transition_registry ~time_controller state_hash
    =
  let open Transition_frontier.Extensions in
  let registration =
    Transition_registry.register transition_registry state_hash
  in
  let%map inclusion =
    Deferred.choose
      [ Deferred.choice
          (Transition_registry.wait registration)
          (Fn.const `Transition_accepted)
      ; Deferred.choice
          ( Block_time.Timeout.create time_controller
              (* We allow up to 20 seconds for the transition
                 to make its way from the transition_writer to
                 the frontier.
                 This value is chosen to be reasonably
                 generous. In theory, this should not take
                 terribly long. But long cycles do happen in
                 our system, and with medium curves those long
                 cycles can be substantial.
              *)
              (Block_time.Span.of_ms 20000L)
              ~f:(Fn.const ())
          |> Block_time.Timeout.to_deferred )
          (Fn.const `Timed_out)
      ]
  in
  Transition_registry.unregister registration ;
  inclusion

let build_breadcrumb_for_produced_block ~logger ~time_controller
    ~precomputed_values ~verifier ~trust_system ?transaction_pool_proxy ~label
    ~parent ~transition ~transition_receipt_time ~staged_ledger_diff () =
  time ~logger ~time_controller label (fun () ->
      Transition_frontier.Breadcrumb.build ~logger ~precomputed_values ~verifier
        ~get_completed_work:(Fn.const None) ~trust_system ~parent ~transition
        ~sender:None (* Consider skipping `All here *)
        ~skip_staged_ledger_verification:`Proofs ~transition_receipt_time
        ?transaction_pool_proxy () )
  |> Deferred.Result.map_error ~f:(function
       | `Invalid_staged_ledger_diff e ->
           `Invalid_staged_ledger_diff (e, Lazy.force staged_ledger_diff)
       | `Invalid_body_reference ->
           `Invalid_staged_ledger_diff
             ( Error.of_string "invalid body reference"
             , Lazy.force staged_ledger_diff )
       | (`Fatal_error _ | `Invalid_staged_ledger_hash _) as err ->
           err )

let record_block_produced_metrics ~scheduled_time =
  Mina_metrics.(Counter.inc_one Block_producer.blocks_produced) ;
  Mina_metrics.Block_producer.(
    Block_production_delay_histogram.observe block_production_delay
      Time.(
        Span.to_ms @@ diff (now ()) @@ Block_time.to_time_exn scheduled_time))

let choose_parent ~logger ~frontier ~block_data =
  let module Breadcrumb = Transition_frontier.Breadcrumb in
  let best_tip = Transition_frontier.best_tip frontier in
  let crumb_global_slot_since_genesis =
    Breadcrumb.protocol_state best_tip
    |> Protocol_state.consensus_state
    |> Consensus.Data.Consensus_state.global_slot_since_genesis
  in
  let block_global_slot_since_genesis =
    Consensus.Proof_of_stake.Data.Block_data.global_slot_since_genesis
      block_data
  in
  if
    Mina_numbers.Global_slot_since_genesis.equal crumb_global_slot_since_genesis
      block_global_slot_since_genesis
  then (
    (* We received a block for this slot over the network before
       attempting to produce our own. Build upon its parent instead
       of attempting (and failing) to build upon the block itself.
    *)
    match
      Transition_frontier.find frontier (Breadcrumb.parent_hash best_tip)
    with
    | Some parent ->
        Some parent
    | None ->
        [%log error]
          "Aborting block production: parent of $best_tip not found in \
           frontier (unexpected case, there is likely a bug somewhere)"
          ~metadata:
            [ ("best_tip", State_hash.to_yojson (Breadcrumb.state_hash best_tip))
            ] ;
        None )
  else Some best_tip

let parent_proof ~logger ~(precomputed_values : Precomputed_values.t)
    ~genesis_breadcrumb ~previous_protocol_state previous_transition =
  let open Interruptible.Let_syntax in
  if
    Consensus.Data.Consensus_state.is_genesis_state
      (Protocol_state.consensus_state previous_protocol_state)
    && Option.is_none precomputed_values.proof_data
  then (
    match%bind Interruptible.uninterruptible (genesis_breadcrumb ()) with
    | Ok block ->
        let proof = Blockchain_snark.Blockchain.proof block in
        Interruptible.lift (Deferred.return proof) (Deferred.never ())
    | Error err ->
        [%log error]
          "Aborting block production: cannot generate a genesis proof"
          ~metadata:[ ("error", Error_json.error_to_yojson err) ] ;
        abort_production () )
  else
    return
      ( Header.protocol_state_proof
      @@ Mina_block.header (With_hash.data previous_transition) )

let prove_block ~logger ~time_controller ~prover ~previous_protocol_state
    ~previous_protocol_state_proof ~protocol_state ~internal_transition
    ~pending_coinbase_witness =
  time ~logger ~time_controller "Protocol_state_proof proving time(ms)"
    (fun () ->
      O1trace.thread "dispatch_block_proving" (fun () ->
          Prover.prove prover ~prev_state:previous_protocol_state
            ~prev_state_proof:previous_protocol_state_proof
            ~next_state:protocol_state internal_transition
            pending_coinbase_witness )
      |> Deferred.Result.map_error ~f:(fun err ->
             `Prover_error
               ( err
               , ( previous_protocol_state_proof
                 , internal_transition
                 , pending_coinbase_witness ) ) ) )

let produce ~genesis_breadcrumb ~context:(module Context : CONTEXT) ~prover
    ~verifier ~trust_system ~get_completed_work ~transaction_resource_pool
    ~frontier_reader ~time_controller ~transition_writer ~log_block_creation
    ~block_reward_threshold ~block_produced_bvar ~slot_tx_end ~slot_chain_end
    ~net ~zkapp_cmd_limit_hardcap ivar
    (scheduled_time, block_data, winner_pubkey) =
  let open Context in
  let module Breadcrumb = Transition_frontier.Breadcrumb in
  let open Interruptible.Let_syntax in
  let rejected_blocks_logger =
    Logger.create ~id:Logger.Logger_id.rejected_blocks ()
  in
  match Broadcast_pipe.Reader.peek frontier_reader with
  | None ->
      log_bootstrap_mode ~logger () ;
      Interruptible.return ()
  | Some frontier -> (
      let global_slot =
        Consensus.Data.Block_data.global_slot_since_genesis block_data
      in
      Internal_tracing.with_slot global_slot
      @@ fun () ->
      [%log internal] "Begin_block_production" ;
      let open Transition_frontier.Extensions in
      let transition_registry =
        get_extension
          (Transition_frontier.extensions frontier)
          Transition_registry
      in
      let%bind crumb =
        match choose_parent ~logger ~frontier ~block_data with
        | Some crumb ->
            return crumb
        | None ->
            abort_production ()
      in
      let start = Block_time.now time_controller in
      [%log info]
        ~metadata:
          [ ("parent_hash", Breadcrumb.parent_hash crumb |> State_hash.to_yojson)
          ; ( "protocol_state"
            , Breadcrumb.protocol_state crumb |> Protocol_state.value_to_yojson
            )
          ]
        "Producing new block with parent $parent_hash%!" ;
      let previous_transition = Breadcrumb.block_with_hash crumb in
      let previous_protocol_state =
        Header.protocol_state
        @@ Mina_block.header (With_hash.data previous_transition)
      in
      let%bind previous_protocol_state_proof =
        parent_proof ~logger ~precomputed_values ~genesis_breadcrumb
          ~previous_protocol_state previous_transition
      in
      [%log internal] "Get_transactions_from_pool" ;
      let transactions =
        Network_pool.Transaction_pool.Resource_pool.transactions
          transaction_resource_pool
        |> Sequence.map
             ~f:Transaction_hash.User_command_with_valid_signature.data
      in
      let%bind () = cancellable_from_here ivar in
      [%log internal] "Generate_next_state" ;
      let%bind next_state_opt =
        generate_next_state ~commit_id ~constraint_constants ~scheduled_time
          ~block_data ~previous_protocol_state ~time_controller
          ~staged_ledger:(Breadcrumb.staged_ledger crumb)
          ~transactions ~get_completed_work ~logger ~log_block_creation
          ~winner_pk:winner_pubkey ~block_reward_threshold
          ~zkapp_cmd_limit:!zkapp_cmd_limit ~zkapp_cmd_limit_hardcap
          ~slot_tx_end ~slot_chain_end ~signature_kind
      in
      [%log internal] "Generate_next_state_done" ;
      match next_state_opt with
      | None ->
          Interruptible.return ()
      | Some (protocol_state, internal_transition, pending_coinbase_witness) ->
          let diff =
            Internal_transition.staged_ledger_diff internal_transition
          in
          let commands = Staged_ledger_diff.commands diff in
          let transactions_count = List.length commands in
          let protocol_state_hashes = Protocol_state.hashes protocol_state in
          let consensus_state_with_hashes =
            { With_hash.hash = protocol_state_hashes
            ; data = Protocol_state.consensus_state protocol_state
            }
          in
          [%log internal] "@produced_block_state_hash"
            ~metadata:
              [ ( "state_hash"
                , `String
                    (Mina_base.State_hash.to_base58_check
                       protocol_state_hashes.state_hash ) )
              ] ;
          Internal_tracing.with_state_hash protocol_state_hashes.state_hash
          @@ fun () ->
          assert_selected_over_parent_and_root
            ~context:(module Context)
            ~frontier ~previous_transition consensus_state_with_hashes ;
          Interruptible.uninterruptible
            (let open Deferred.Let_syntax in
            let emit_breadcrumb () =
              let open Deferred.Result.Let_syntax in
              [%log internal]
                ~metadata:[ ("transactions_count", `Int transactions_count) ]
                "Produce_state_transition_proof" ;
              let%bind protocol_state_proof =
                prove_block ~logger ~time_controller ~prover
                  ~previous_protocol_state ~previous_protocol_state_proof
                  ~protocol_state ~internal_transition ~pending_coinbase_witness
              in
              let staged_ledger_diff =
                Internal_transition.staged_ledger_diff internal_transition
              in
              let previous_state_hash =
                (Protocol_state.hashes previous_protocol_state).state_hash
              in
              [%log internal] "Produce_chain_transition_proof" ;
              let delta_block_chain_proof =
                Transition_chain_prover.prove
                  ~length:(Mina_numbers.Length.to_int consensus_constants.delta)
                  ~frontier previous_state_hash
                |> Option.value_exn
              in
              [%log internal] "Produce_validated_transition" ;
              let header =
                Header.create ~protocol_state ~protocol_state_proof
                  ~delta_block_chain_proof
                  ?proposed_protocol_version_opt:
                    (Protocol_version.get_proposed_opt ())
                  ()
              in
              let body = Body.create staged_ledger_diff in
              let%bind transition =
                validate_produced_block
                  ~context:(module Context)
                  ~frontier ~previous_protocol_state ~previous_state_hash
                  ~protocol_state_hashes ~header ~body
                |> Deferred.return
              in
              let transition_receipt_time = Some (Time.now ()) in
              let%bind breadcrumb =
                build_breadcrumb_for_produced_block ~logger ~time_controller
                  ~precomputed_values ~verifier ~trust_system
                  ~transaction_pool_proxy:
                    { find_by_hash =
                        Network_pool.Transaction_pool.Resource_pool.find_by_hash
                          transaction_resource_pool
                    }
                  ~label:"Build breadcrumb on produced block" ~parent:crumb
                  ~transition ~transition_receipt_time
                  ~staged_ledger_diff:
                    ( lazy
                      (Staged_ledger_diff.read_all_proofs_from_disk
                         staged_ledger_diff ) )
                  ()
              in
              let txs =
                Mina_block.transactions ~constraint_constants
                  (Breadcrumb.block breadcrumb)
                |> List.map ~f:Transaction.yojson_summary_with_status
              in
              [%log internal] "@block_metadata"
                ~metadata:
                  [ ( "blockchain_length"
                    , Mina_numbers.Length.to_yojson
                      @@ Mina_block.blockchain_length
                      @@ Breadcrumb.block breadcrumb )
                  ; ("transactions", `List txs)
                  ] ;
              [%str_log info]
                ~metadata:[ ("breadcrumb", Breadcrumb.to_yojson breadcrumb) ]
                Block_produced ;
              (* let uptime service (and any other waiters) know about breadcrumb *)
              Bvar.broadcast block_produced_bvar breadcrumb ;
              record_block_produced_metrics ~scheduled_time ;
              [%log internal] "Send_breadcrumb_to_transition_frontier" ;
              let%bind.Async.Deferred () =
                Strict_pipe.Writer.write transition_writer
                  ( breadcrumb
                  , `Built_on (Transition_frontier.generation frontier) )
              in
              let metadata =
                [ ( "state_hash"
                  , State_hash.to_yojson protocol_state_hashes.state_hash )
                ]
              in
              [%log internal] "Wait_for_confirmation" ;
              [%log debug] ~metadata
                "Waiting for block $state_hash to be inserted into frontier" ;
              let%bind.Async.Deferred inclusion =
                wait_for_frontier_inclusion ~transition_registry
                  ~time_controller protocol_state_hashes.state_hash
              in
              match inclusion with
              | `Transition_accepted ->
                  [%log internal] "Transition_accepted" ;
                  [%log info] ~metadata
                    "Generated transition $state_hash was accepted into \
                     transition frontier" ;
                  Deferred.map ~f:Result.return
                    (Mina_networking.broadcast_state net
                       ( Breadcrumb.block_with_hash breadcrumb
                       |> With_hash.map ~f:Mina_block.read_all_proofs_from_disk
                       ) )
              | `Timed_out ->
                  (* FIXME #3167: this should be fatal, and more
                     importantly, shouldn't happen.
                  *)
                  [%log internal] "Transition_accept_timeout" ;
                  let msg : (_, unit, string, unit) format4 =
                    "Timed out waiting for generated transition $state_hash to \
                     enter transition frontier. Continuing to produce new \
                     blocks anyway. This may mean your CPU is overloaded. \
                     Consider disabling `-run-snark-worker` if it's \
                     configured."
                  in
                  let span =
                    Block_time.diff (Block_time.now time_controller) start
                  in
                  let metadata =
                    [ span_metadata span
                    ; ( "protocol_state"
                      , Protocol_state.Value.to_yojson protocol_state )
                    ]
                    @ metadata
                  in
                  [%log' debug rejected_blocks_logger] ~metadata msg ;
                  [%log fatal] ~metadata msg ;
                  return ()
            in
            let%bind res = emit_breadcrumb () in
            let span = Block_time.diff (Block_time.now time_controller) start in
            handle_block_production_errors ~logger ~rejected_blocks_logger
              ~time_taken:span ~previous_protocol_state ~protocol_state res) )

let generate_genesis_proof_if_needed ~genesis_breadcrumb ~frontier_reader () =
  match Broadcast_pipe.Reader.peek frontier_reader with
  | Some transition_frontier ->
      let consensus_state =
        Transition_frontier.best_tip transition_frontier
        |> Transition_frontier.Breadcrumb.consensus_state
      in
      if Consensus.Data.Consensus_state.is_genesis_state consensus_state then
        genesis_breadcrumb () |> Deferred.ignore_m
      else Deferred.return ()
  | None ->
      Deferred.return ()

let pregenerate_genesis_proof_one_slot_before
    ~(protocol_constants : Genesis_constants.Protocol.t) ~time_controller
    ~genesis_breadcrumb ~frontier_reader slot_start_ms =
  (* Attempt to generate a genesis proof in the slot
     immediately before we'll actually need it, so that
     it isn't limiting our block production time in the
     won slot.
     This also allows non-genesis blocks to be received
     in the meantime and alleviate the need to produce
     one at all, if this won't have block height 1.
  *)
  let scheduled_genesis_time =
    time_of_ms
      Int64.(slot_start_ms - of_int protocol_constants.block_window_duration_ms)
  in
  let span_till_time =
    Block_time.diff scheduled_genesis_time (Block_time.now time_controller)
    |> Block_time.Span.to_time_span
  in
  let%bind () = after span_till_time in
  generate_genesis_proof_if_needed ~genesis_breadcrumb ~frontier_reader ()

let sync_vrf_evaluator ~logger ~vrf_evaluator ~vrf_poll_interval
    ~vrf_evaluation_state ~epoch_data_for_vrf ~previous_check_next_epoch
    ~previous_check_slot =
  let next_epoch =
    Mina_numbers.Length.succ
      epoch_data_for_vrf.Consensus.Data.Epoch_data_for_vrf.epoch
  in
  let new_global_slot = epoch_data_for_vrf.global_slot in
  let%bind () =
    if Mina_numbers.Length.(next_epoch > previous_check_next_epoch) then
      Vrf_evaluation_state.update_epoch_data ~vrf_evaluator ~epoch_data_for_vrf
        ~logger vrf_evaluation_state ~vrf_poll_interval
    else Deferred.unit
  in
  (*Poll once every slot if the evaluation for the epoch is not completed or the evaluation is completed*)
  if
    Mina_numbers.Global_slot_since_hard_fork.(
      new_global_slot > previous_check_slot)
    && not (Vrf_evaluation_state.finished vrf_evaluation_state)
  then
    Vrf_evaluation_state.poll ~vrf_evaluator ~logger vrf_evaluation_state
      ~vrf_poll_interval
  else Deferred.unit

let won_slot_timing ~current_global_slot winning_global_slot =
  if
    Mina_numbers.Global_slot_since_hard_fork.(
      current_global_slot = winning_global_slot)
  then `Now
  else
    match
      Mina_numbers.Global_slot_since_hard_fork.diff winning_global_slot
        current_global_slot
    with
    | None ->
        `Passed
    | Some slot_diff ->
        `In slot_diff

let%test_module "won_slot_timing" =
  ( module struct
    module Quickcheck = Core.Quickcheck
    module Slot = Mina_numbers.Global_slot_since_hard_fork
    module Span = Mina_numbers.Global_slot_span

    let classify ~current won = won_slot_timing ~current_global_slot:current won

    let earlier_and_later =
      let open Quickcheck.Let_syntax in
      let%bind earlier =
        Slot.gen_incl Slot.zero (Slot.of_int (Slot.to_int Slot.max_value - 1))
      in
      let%map later =
        Slot.gen_incl (Slot.add earlier (Span.of_int 1)) Slot.max_value
      in
      (earlier, later)

    let%test_unit "the current slot is produced now" =
      Quickcheck.test Slot.gen ~sexp_of:Slot.sexp_of_t ~f:(fun slot ->
          match classify ~current:slot slot with
          | `Now ->
              ()
          | `Passed | `In _ ->
              failwith "expected `Now" )

    let%test_unit "an earlier slot has passed" =
      Quickcheck.test earlier_and_later ~sexp_of:[%sexp_of: Slot.t * Slot.t]
        ~f:(fun (won, current) ->
          match classify ~current won with
          | `Passed ->
              ()
          | `Now | `In _ ->
              failwith "expected `Passed" )

    let%test_unit "a later slot is the slot difference away" =
      Quickcheck.test earlier_and_later ~sexp_of:[%sexp_of: Slot.t * Slot.t]
        ~f:(fun (current, won) ->
          match classify ~current won with
          | `In slots ->
              [%test_eq: Slot.t] (Slot.add current slots) won
          | `Now | `Passed ->
              failwith "expected `In" )

    let%test_unit "adjacent slots" =
      let current = Slot.of_int 100 in
      ( match classify ~current (Slot.of_int 99) with
      | `Passed ->
          ()
      | `Now | `In _ ->
          failwith "expected `Passed for the previous slot" ) ;
      match classify ~current (Slot.of_int 101) with
      | `In slots ->
          [%test_eq: int] (Span.to_int slots) 1
      | `Now | `Passed ->
          failwith "expected `In for the next slot"
  end )

module Next_step = struct
  type production =
    Block_time.t
    * Consensus.Data.Block_data.t
    * Signature_lib.Public_key.Compressed.t

  type t =
    | Check_vrf_now
    | Check_vrf_at of Block_time.t
    | Check_vrf_at_epoch_end of Block_time.t
    | Poll_vrf_then_check of Mina_numbers.Global_slot_since_hard_fork.t
    | Produce_now of production
    | Schedule_production of production
end

let decide_next_step ~context:(module Context : CONTEXT) ~now ~coinbase_receiver
    ~vrf_evaluator_status ~epoch_data_for_vrf ~ledger_snapshot slot_won :
    Next_step.t =
  let new_global_slot =
    epoch_data_for_vrf.Consensus.Data.Epoch_data_for_vrf.global_slot
  in
  let open Context in
  match slot_won with
  | None -> (
      match (vrf_evaluator_status : Vrf_evaluation_state.status) with
      | Completed ->
          let epoch_end_time =
            Consensus.Hooks.epoch_end_time ~constants:consensus_constants
              epoch_data_for_vrf.epoch
          in
          [%log info] "No more slots won in this epoch" ;
          Check_vrf_at_epoch_end epoch_end_time
      | At last_slot ->
          Poll_vrf_then_check last_slot
      | Start ->
          Poll_vrf_then_check new_global_slot )
  | Some (slot_won : Consensus.Data.Slot_won.t) -> (
      let winning_global_slot = slot_won.global_slot in
      let slot, epoch =
        let t =
          Consensus.Data.Consensus_time.of_global_slot winning_global_slot
            ~constants:consensus_constants
        in
        Consensus.Data.Consensus_time.(slot t, epoch t)
      in
      [%log info] "Block producer won slot $slot in epoch $epoch"
        ~metadata:
          [ ( "slot"
            , Mina_numbers.Global_slot_since_genesis.(
                to_yojson @@ of_uint32 slot) )
          ; ("epoch", Mina_numbers.Length.to_yojson epoch)
          ] ;
      let curr_global_slot =
        Consensus.Data.Consensus_time.(
          of_time_exn ~constants:consensus_constants now |> to_global_slot)
      in
      let winner_pk = fst slot_won.delegator in
      let data =
        Consensus.Hooks.get_block_data ~slot_won ~ledger_snapshot
          ~coinbase_receiver
      in
      match
        won_slot_timing ~current_global_slot:curr_global_slot
          winning_global_slot
      with
      | `Now ->
          (*produce now*)
          [%log info] "Producing a block now" ;
          Produce_now (now, data, winner_pk)
      | `Passed ->
          [%log warn]
            "Skipping block production for global slot $slot_won because it \
             has passed. Current global slot is $curr_slot"
            ~metadata:
              [ ( "slot_won"
                , Mina_numbers.Global_slot_since_hard_fork.to_yojson
                    winning_global_slot )
              ; ( "curr_slot"
                , Mina_numbers.Global_slot_since_hard_fork.to_yojson
                    curr_global_slot )
              ] ;
          Check_vrf_now
      | `In slot_diff ->
          [%log info] "Producing a block in $slots slots"
            ~metadata:
              [ ("slots", Mina_numbers.Global_slot_span.to_yojson slot_diff) ] ;
          let scheduled_time =
            Consensus.Data.Consensus_time.(
              start_time ~constants:consensus_constants
                (of_global_slot ~constants:consensus_constants
                   winning_global_slot ))
          in
          Schedule_production (scheduled_time, data, winner_pk) )

let producer_timing : Next_step.t -> _ option = function
  | Check_vrf_now | Check_vrf_at _ ->
      None
  | Check_vrf_at_epoch_end time ->
      Some (`Check_again time)
  | Poll_vrf_then_check slot ->
      Some (`Evaluating_vrf slot)
  | Produce_now (_, data, winner_pk) ->
      Some (`Produce_now (data, winner_pk))
  | Schedule_production (time, data, winner_pk) ->
      Some (`Produce (time_to_ms time, data, winner_pk))

let iteration ~(act : Next_step.t -> unit Deferred.t)
    ~context:(module Context : CONTEXT) ~vrf_evaluator ~time_controller
    ~coinbase_receiver ~set_next_producer_timing ~transition_frontier
    ~vrf_evaluation_state ~epoch_data_for_vrf ~ledger_snapshot
    ~previous_check_next_epoch ~previous_check_slot =
  O1trace.thread "block_producer_iteration"
  @@ fun () ->
  let consensus_state =
    Transition_frontier.(
      best_tip transition_frontier |> Breadcrumb.consensus_state)
  in
  let open Context in
  let%bind () =
    sync_vrf_evaluator ~logger ~vrf_evaluator ~vrf_poll_interval
      ~vrf_evaluation_state ~epoch_data_for_vrf ~previous_check_next_epoch
      ~previous_check_slot
  in
  let next_step =
    let slot_won = Core.Queue.dequeue vrf_evaluation_state.queue in
    decide_next_step
      ~context:(module Context)
      ~now:(Block_time.now time_controller)
      ~coinbase_receiver:!coinbase_receiver
      ~vrf_evaluator_status:
        (Vrf_evaluation_state.evaluator_status vrf_evaluation_state)
      ~epoch_data_for_vrf ~ledger_snapshot slot_won
  in
  Option.iter (producer_timing next_step) ~f:(fun timing ->
      set_next_producer_timing timing consensus_state ) ;
  act next_step

let run ~context:(module Context : CONTEXT) ~vrf_evaluator ~prover ~verifier
    ~trust_system ~get_completed_work ~transaction_resource_pool
    ~time_controller ~consensus_local_state ~coinbase_receiver ~frontier_reader
    ~transition_writer ~set_next_producer_timing ~log_block_creation
    ~block_reward_threshold ~block_produced_bvar ~vrf_evaluation_state ~net
    ~zkapp_cmd_limit_hardcap =
  let open Context in
  Option.iter block_reward_threshold ~f:(fun threshold ->
      if Currency.Amount.(threshold > constraint_constants.coinbase_amount) then
        [%log warn]
          "Minimum block reward threshold $threshold is greater than the \
           coinbase amount $coinbase_amount. This node may produce empty \
           blocks unless transaction fees or supercharged coinbase raise the \
           block reward above the threshold"
          ~metadata:
            [ ("threshold", Currency.Amount.to_yojson threshold)
            ; ( "coinbase_amount"
              , Currency.Amount.to_yojson constraint_constants.coinbase_amount
              )
            ] ) ;
  O1trace.sync_thread "produce_blocks" (fun () ->
      let genesis_breadcrumb =
        genesis_breadcrumb_creator ~context:(module Context) prover
      in
      let slot_tx_end =
        Runtime_config.slot_tx_end precomputed_values.runtime_config
      in
      let slot_chain_end =
        Runtime_config.slot_chain_end precomputed_values.runtime_config
      in
      let produce =
        produce ~genesis_breadcrumb
          ~context:(module Context : CONTEXT)
          ~prover ~verifier ~trust_system ~get_completed_work
          ~transaction_resource_pool ~frontier_reader ~time_controller
          ~transition_writer ~log_block_creation ~block_reward_threshold
          ~block_produced_bvar ~slot_tx_end ~slot_chain_end ~net
          ~zkapp_cmd_limit_hardcap
      in
      let module Breadcrumb = Transition_frontier.Breadcrumb in
      let production_supervisor = Singleton_supervisor.create ~task:produce in
      let scheduler = Singleton_scheduler.create time_controller in
      let rec check_next_block_timing ~previous_check_slot
          ~previous_check_next_epoch () =
        (* Begin checking for the ability to produce a block *)
        match Broadcast_pipe.Reader.peek frontier_reader with
        | None ->
            log_bootstrap_mode ~logger () ;
            don't_wait_for
              (let%map () = wait_for_frontier frontier_reader in
               check_next_block_timing ~previous_check_slot
                 ~previous_check_next_epoch () )
        | Some transition_frontier ->
            let consensus_state =
              Transition_frontier.best_tip transition_frontier
              |> Breadcrumb.consensus_state
            in
            let now = Block_time.now time_controller in
            let epoch_data_for_vrf, ledger_snapshot =
              O1trace.sync_thread "get_epoch_data_for_vrf" (fun () ->
                  Consensus.Hooks.get_epoch_data_for_vrf
                    ~constants:consensus_constants (time_to_ms now)
                    consensus_state ~local_state:consensus_local_state ~logger )
            in
            let next_epoch =
              Mina_numbers.Length.succ epoch_data_for_vrf.epoch
            in
            let new_global_slot = epoch_data_for_vrf.global_slot in
            let log_if_slot_diff_is_less_than =
              let current_global_slot =
                Consensus.Data.Consensus_time.(
                  to_global_slot
                    (of_time_exn ~constants:consensus_constants
                       (Block_time.now time_controller) ))
              in
              fun ~diff_limit ~every ~message -> function
                | None ->
                    ()
                | Some slot ->
                    let slot_diff =
                      let open Mina_numbers in
                      Option.map ~f:Global_slot_span.to_int
                      @@ Global_slot_since_hard_fork.diff slot
                           current_global_slot
                    in
                    Option.iter slot_diff ~f:(fun slot_diff' ->
                        if slot_diff' <= diff_limit && slot_diff' mod every = 0
                        then
                          [%log info] message
                            ~metadata:[ ("slot_diff", `Int slot_diff') ] )
            in
            log_if_slot_diff_is_less_than ~diff_limit:480 ~every:60
              ~message:
                "Block producer will stop producing blocks after $slot_diff \
                 slots"
              slot_chain_end ;
            log_if_slot_diff_is_less_than ~diff_limit:480 ~every:60
              ~message:
                "Block producer will begin producing only empty blocks after \
                 $slot_diff slots"
              slot_tx_end ;
            let next_vrf_check_now =
              check_next_block_timing ~previous_check_slot:new_global_slot
                ~previous_check_next_epoch:next_epoch
            in
            (* TODO: Re-enable this assertion when it doesn't fail dev demos
             *       (see #5354)
             * assert (
                   Consensus.Hooks.required_local_state_sync
                    ~constants:consensus_constants ~consensus_state
                    ~local_state:consensus_local_state
                   = None ) ; *)
            let produce_block_now triple =
              ignore
                ( Interruptible.finally
                    (Singleton_supervisor.dispatch production_supervisor triple)
                    ~f:next_vrf_check_now
                  : (_, _) Interruptible.t )
            in
            let rec act : Next_step.t -> unit Deferred.t = function
              | Check_vrf_now ->
                  Deferred.return (next_vrf_check_now ())
              | Check_vrf_at time | Check_vrf_at_epoch_end time ->
                  Deferred.return
                    (Singleton_scheduler.schedule scheduler time
                       ~f:next_vrf_check_now )
              (*Keep trying until we get some slots*)
              | Poll_vrf_then_check _ ->
                  let%bind () = Async.after vrf_poll_interval in
                  let%bind () =
                    Vrf_evaluation_state.poll ~vrf_evaluator ~logger
                      vrf_evaluation_state ~vrf_poll_interval
                  in
                  act (Check_vrf_at (Block_time.now time_controller))
              | Produce_now production ->
                  Mina_metrics.(Counter.inc_one Block_producer.slots_won) ;
                  let%bind () =
                    generate_genesis_proof_if_needed ~genesis_breadcrumb
                      ~frontier_reader ()
                  in
                  Deferred.return (produce_block_now production)
              | Schedule_production ((time, _, _) as production) ->
                  Mina_metrics.(Counter.inc_one Block_producer.slots_won) ;
                  don't_wait_for
                    (pregenerate_genesis_proof_one_slot_before
                       ~protocol_constants:
                         precomputed_values.genesis_constants.protocol
                       ~time_controller ~genesis_breadcrumb ~frontier_reader
                       (time_to_ms time) ) ;
                  Singleton_scheduler.schedule scheduler time ~f:(fun () ->
                      produce_block_now production ) ;
                  Deferred.unit
            in
            don't_wait_for
              ( iteration ~act
                  ~context:(module Context)
                  ~vrf_evaluator ~time_controller ~coinbase_receiver
                  ~set_next_producer_timing ~transition_frontier
                  ~vrf_evaluation_state ~epoch_data_for_vrf ~ledger_snapshot
                  ~previous_check_next_epoch ~previous_check_slot
                : unit Deferred.t )
      in
      let start () =
        check_next_block_timing
          ~previous_check_slot:Mina_numbers.Global_slot_since_hard_fork.zero
          ~previous_check_next_epoch:Mina_numbers.Length.zero ()
      in
      let genesis_state_timestamp =
        consensus_constants.genesis_state_timestamp
      in
      (* if the producer starts before genesis, sleep until genesis *)
      let now = Block_time.now time_controller in
      if Block_time.( >= ) now genesis_state_timestamp then start ()
      else
        let time_till_genesis = Block_time.diff genesis_state_timestamp now in
        [%log warn]
          ~metadata:
            [ ( "time_till_genesis"
              , `Int
                  (Int64.to_int_exn (Block_time.Span.to_ms time_till_genesis))
              )
            ]
          "Node started before genesis: waiting $time_till_genesis \
           milliseconds before starting block producer" ;
        ignore
          ( Block_time.Timeout.create time_controller time_till_genesis
              ~f:(fun _ -> start ())
            : unit Block_time.Timeout.t ) )

let run_precomputed ~context:(module Context : CONTEXT) ~verifier ~trust_system
    ~time_controller ~frontier_reader ~transition_writer ~precomputed_blocks =
  let open Context in
  let rejected_blocks_logger =
    Logger.create ~id:Logger.Logger_id.rejected_blocks ()
  in
  let start = Block_time.now time_controller in
  let module Breadcrumb = Transition_frontier.Breadcrumb in
  (* accounts_accessed, accounts_created, tokens_used are unused here
     those fields are in precomputed blocks to add to the
     archive db, they're not needed for replaying blocks
  *)
  let produce
      { Precomputed.scheduled_time
      ; protocol_state
      ; protocol_state_proof
      ; staged_ledger_diff
      ; delta_transition_chain_proof = delta_block_chain_proof
      ; protocol_version = _
      ; proposed_protocol_version = _
      ; accounts_accessed = _
      ; accounts_created = _
      ; tokens_used = _
      } =
    let protocol_state_hashes = Protocol_state.hashes protocol_state in
    let consensus_state_with_hashes =
      { With_hash.hash = protocol_state_hashes
      ; data = Protocol_state.consensus_state protocol_state
      }
    in
    match Broadcast_pipe.Reader.peek frontier_reader with
    | None ->
        log_bootstrap_mode ~logger () ;
        return ()
    | Some frontier ->
        let open Transition_frontier.Extensions in
        let transition_registry =
          get_extension
            (Transition_frontier.extensions frontier)
            Transition_registry
        in
        let crumb = Transition_frontier.best_tip frontier in
        [%log trace]
          ~metadata:[ ("breadcrumb", Breadcrumb.to_yojson crumb) ]
          "Emitting precomputed block with parent $breadcrumb%!" ;
        let previous_transition = Breadcrumb.block_with_hash crumb in
        let previous_protocol_state =
          Header.protocol_state
          @@ Mina_block.header (With_hash.data previous_transition)
        in
        assert_selected_over_parent_and_root
          ~context:(module Context)
          ~frontier ~previous_transition consensus_state_with_hashes ;
        let emit_breadcrumb () =
          let open Deferred.Result.Let_syntax in
          let previous_protocol_state_hash =
            State_hash.With_state_hashes.state_hash previous_transition
          in
          let header =
            Header.create ~protocol_state ~protocol_state_proof
              ~delta_block_chain_proof ()
          in
          let body =
            Body.create
              (Staged_ledger_diff.write_all_proofs_to_disk ~signature_kind
                 ~proof_cache_db staged_ledger_diff )
          in
          let%bind transition =
            validate_produced_block
              ~context:(module Context)
              ~frontier ~previous_protocol_state
              ~previous_state_hash:previous_protocol_state_hash
              ~protocol_state_hashes ~header ~body
            |> Deferred.return
          in
          let transition_receipt_time = None in
          let%bind breadcrumb =
            build_breadcrumb_for_produced_block ~logger ~time_controller
              ~precomputed_values ~verifier ~trust_system
              ~label:"Build breadcrumb on produced block (precomputed)"
              ~parent:crumb ~transition ~transition_receipt_time
              ~staged_ledger_diff:(Lazy.from_val staged_ledger_diff)
              ()
          in
          [%str_log trace]
            ~metadata:[ ("breadcrumb", Breadcrumb.to_yojson breadcrumb) ]
            Block_produced ;
          let metadata =
            [ ( "state_hash"
              , State_hash.to_yojson protocol_state_hashes.state_hash )
            ]
          in
          record_block_produced_metrics ~scheduled_time ;
          let%bind.Async.Deferred () =
            Strict_pipe.Writer.write transition_writer
              (breadcrumb, `Built_on (Transition_frontier.generation frontier))
          in
          [%log debug] ~metadata
            "Waiting for block $state_hash to be inserted into frontier" ;
          let%bind.Async.Deferred inclusion =
            wait_for_frontier_inclusion ~transition_registry ~time_controller
              protocol_state_hashes.state_hash
          in
          match inclusion with
          | `Transition_accepted ->
              [%log info] ~metadata
                "Generated transition $state_hash was accepted into transition \
                 frontier" ;
              return ()
          | `Timed_out ->
              (* FIXME #3167: this should be fatal, and more importantly,
                 shouldn't happen.
              *)
              [%log fatal] ~metadata
                "Timed out waiting for generated transition $state_hash to \
                 enter transition frontier. Continuing to produce new blocks \
                 anyway. This may mean your CPU is overloaded. Consider \
                 disabling `-run-snark-worker` if it's configured." ;
              return ()
        in
        let%bind res = emit_breadcrumb () in
        let span = Block_time.diff (Block_time.now time_controller) start in
        handle_block_production_errors ~logger ~rejected_blocks_logger
          ~time_taken:span ~previous_protocol_state ~protocol_state res
  in
  let rec emit_next_block precomputed_blocks =
    (* Begin checking for the ability to produce a block *)
    match Broadcast_pipe.Reader.peek frontier_reader with
    | None ->
        log_bootstrap_mode ~logger () ;
        let%bind () = wait_for_frontier frontier_reader in
        emit_next_block precomputed_blocks
    | Some _transition_frontier -> (
        match Sequence.next precomputed_blocks with
        | Some (precomputed_block, precomputed_blocks) ->
            let new_time_offset =
              Time.diff (Time.now ())
                (Block_time.to_time_exn
                   precomputed_block.Precomputed.scheduled_time )
            in
            [%log info]
              "Changing time offset from $old_time_offset to $new_time_offset"
              ~metadata:
                [ ( "old_time_offset"
                  , `String
                      (Time.Span.to_string_hum
                         (Block_time.Controller.get_time_offset ~logger) ) )
                ; ( "new_time_offset"
                  , `String (Time.Span.to_string_hum new_time_offset) )
                ] ;
            Block_time.Controller.set_time_offset new_time_offset ;
            let%bind () = produce precomputed_block in
            emit_next_block precomputed_blocks
        | None ->
            return () )
  in
  emit_next_block precomputed_blocks
