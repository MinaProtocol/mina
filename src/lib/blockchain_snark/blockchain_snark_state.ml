open Core_kernel
open Snark_params
open Tick
open Mina_base
open Mina_state
open Pickles_types

include struct
  open Snarky_backendless.Request

  type _ t +=
    | Prev_state : Protocol_state.Value.t t
    | Prev_state_proof : Nat.N2.n Pickles.Proof.t t
    | Transition : Snark_transition.Value.t t
    | Txn_snark : Transaction_snark.Statement.With_sok.t t
    | Txn_snark_proof : Nat.N2.n Pickles.Proof.t t
    | New_state : Protocol_state.Value.t t
end

module Witness = struct
  type t =
    { prev_state : Protocol_state.Value.t
    ; prev_state_proof : Nat.N2.n Pickles.Proof.t
    ; transition : Snark_transition.Value.t
    ; txn_snark : Transaction_snark.Statement.With_sok.t
    ; txn_snark_proof : Nat.N2.n Pickles.Proof.t
    }
end

let blockchain_handler on_unhandled
    { Witness.prev_state
    ; prev_state_proof
    ; transition
    ; txn_snark
    ; txn_snark_proof
    } =
  let open Snarky_backendless.Request in
  fun (With { request; respond } as r) ->
    let k x = respond (Provide x) in
    match request with
    | Prev_state ->
        k prev_state
    | Prev_state_proof ->
        k prev_state_proof
    | Transition ->
        k transition
    | Txn_snark ->
        k txn_snark
    | Txn_snark_proof ->
        k txn_snark_proof
    | _ ->
        on_unhandled r

let wrap_handler h w =
  match h with
  | None ->
      blockchain_handler
        (fun (Snarky_backendless.Request.With { respond; _ }) ->
          respond Unhandled )
        w
  | Some h ->
      (* TODO: Clean up the handler composition interface. *)
      fun r -> blockchain_handler h w r

let new_state_handler (new_state : Protocol_state.Value.t) on_unhandled
    (Snarky_backendless.Request.With { request; respond } as r) =
  match request with
  | New_state ->
      respond (Provide new_state)
  | _ ->
      on_unhandled r

let check_proved ~(expected : Protocol_state.Value.t) (proved : State_hash.t) =
  let expected = (Protocol_state.hashes expected).state_hash in
  if State_hash.equal expected proved then Ok ()
  else
    Or_error.errorf
      !"Blockchain snark proved the state with hash %{sexp: State_hash.t}, but \
        expected %{sexp: State_hash.t}"
      proved expected

module Impl = Pickles.Impls.Step

let non_pc_registers_equal_var t1 t2 =
  Impl.make_checked (fun () ->
      let module F = Core_kernel.Field in
      let ( ! ) eq x1 x2 = Impl.run_checked (eq x1 x2) in
      let f eq acc field = eq (F.get field t1) (F.get field t2) :: acc in
      Registers.Fields.fold ~init:[]
        ~first_pass_ledger:(f !Frozen_ledger_hash.equal_var)
        ~second_pass_ledger:(f !Frozen_ledger_hash.equal_var)
        ~pending_coinbase_stack:(fun acc f ->
          let () = F.get f t1 and () = F.get f t2 in
          acc )
        ~local_state:(fun acc f ->
          Local_state.Checked.equal' (F.get f t1) (F.get f t2) @ acc )
        ~fee_excess:(f !Fee_excess.equal_checked)
        ~total_currency:(f !Currency.Amount.equal_var)
        ~ledger_after_coinbase:(f !Frozen_ledger_hash.equal_var)
        ~total_supply_after_coinbase:(f !Currency.Amount.equal_var)
        ~blockchain_snarked_up_to_height:(f !Mina_numbers.Length.Checked.equal)
      |> Impl.Boolean.all )

let statements_connected (s1 : Transaction_snark.Statement.Checked.t)
    (s2 : Transaction_snark.Statement.Checked.t) =
  Impl.make_checked (fun () ->
      let module F = Core_kernel.Field in
      let ( ! ) eq x1 x2 = Impl.run_checked (eq x1 x2) in
      let f eq acc field =
        eq (F.get field s1.target) (F.get field s2.source) :: acc
      in
      let ledgers acc _ = acc in
      let ledgers_connected =
        Snarked_ledger_state.(
          valid_ledgers_at_merge_checked
            (Statement_ledgers.of_statement s1)
            (Statement_ledgers.of_statement s2))
      in
      Registers.Fields.fold ~init:[ ledgers_connected ]
        ~first_pass_ledger:ledgers ~second_pass_ledger:ledgers
        ~pending_coinbase_stack:(fun acc _ -> acc)
        ~local_state:(fun acc field ->
          Local_state.Checked.equal_ignoring_ledger' (F.get field s1.target)
            (F.get field s2.source)
          @ acc )
        ~fee_excess:(f !Fee_excess.equal_checked)
        ~total_currency:(f !Currency.Amount.equal_var)
        ~ledger_after_coinbase:(f !Frozen_ledger_hash.equal_var)
        ~total_supply_after_coinbase:(f !Currency.Amount.equal_var)
        ~blockchain_snarked_up_to_height:(f !Mina_numbers.Length.Checked.equal)
      |> Impl.Boolean.all )

let txn_statement_ledger_hashes_equal
    (s1 : Transaction_snark.Statement.Checked.t)
    (s2 : Transaction_snark.Statement.Checked.t) =
  Impl.make_checked (fun () ->
      let module F = Core_kernel.Field in
      let ( ! ) x = Impl.run_checked x in
      let source_eq =
        !(non_pc_registers_equal_var
            { s1.source with pending_coinbase_stack = () }
            { s2.source with pending_coinbase_stack = () } )
      in
      let target_eq =
        !(non_pc_registers_equal_var
            { s1.target with pending_coinbase_stack = () }
            { s2.target with pending_coinbase_stack = () } )
      in
      let left_ledger_eq =
        !(Frozen_ledger_hash.equal_var s1.connecting_ledger_left
            s2.connecting_ledger_left )
      in
      let right_ledger_eq =
        !(Frozen_ledger_hash.equal_var s1.connecting_ledger_right
            s2.connecting_ledger_right )
      in

      Impl.Boolean.all [ source_eq; target_eq; left_ledger_eq; right_ledger_eq ] )

(* Blockchain_snark ~old ~nonce ~ledger_snark ~ledger_hash ~timestamp ~new_hash
      Input:
        old : Blockchain.t
        old_snark : proof
        nonce : int
        work_snark : proof
        ledger_hash : Ledger_hash.t
        timestamp : Time.t
        new_hash : State_hash.t
      Witness:
        transition : Transition.t
      such that
        the old_snark verifies against old
        new = update_with_asserts(old, nonce, timestamp, ledger_hash)
        hash(new) = new_hash
        the work_snark verifies against the old.ledger_hash and new_ledger_hash
        new.timestamp > old.timestamp
        transition consensus data is valid
        new consensus state is a function of the old consensus state
*)
let%snarkydef_ step ~(logger : Logger.t)
    ~(proof_level : Genesis_constants.Proof_level.t)
    ~(constraint_constants : Genesis_constants.Constraint_constants.t) new_state
    : _ Tick.Checked.t =
  let new_state_output = new_state in
  let new_state_ref = Data_as_hash.prover_value new_state in
  let expected_state_hash =
    State_hash.var_of_hash_packed (Data_as_hash.hash new_state)
  in
  let%bind transition =
    with_label __LOC__ (fun () ->
        exists Snark_transition.typ ~request:(As_prover.return Transition) )
  in
  let%bind txn_snark =
    with_label __LOC__ (fun () ->
        exists Transaction_snark.Statement.With_sok.typ
          ~request:(As_prover.return Txn_snark) )
  in
  let%bind ( previous_state
           , previous_state_hash
           , previous_blockchain_proof_input
           , previous_state_body_hash ) =
    let%bind prev_state_ref =
      with_label __LOC__ (fun () ->
          exists (Typ.prover_value ()) ~request:(As_prover.return Prev_state) )
    in
    let%bind t =
      with_label __LOC__ (fun () ->
          exists
            (Protocol_state.typ ~constraint_constants)
            ~compute:(As_prover.read (Typ.prover_value ()) prev_state_ref) )
    in
    let%map previous_state_hash, body = Protocol_state.hash_checked t in
    let previous_blockchain_proof_input =
      Data_as_hash.make_unsafe
        (State_hash.var_to_field previous_state_hash)
        prev_state_ref
    in
    (t, previous_state_hash, previous_blockchain_proof_input, body)
  in
  let%bind txn_stmt_ledger_hashes_didn't_change =
    txn_statement_ledger_hashes_equal
      (previous_state |> Protocol_state.blockchain_state).ledger_proof_statement
      { txn_snark with sok_digest = () }
  in
  let previous_total_currency =
    Consensus.Data.Consensus_state.total_currency_var
      (Protocol_state.consensus_state previous_state)
  in
  let%bind total_currency =
    (* The total currency only moves when the txn statement represents a new
       ledger transition; the transaction snark is what proves the new value
       follows from the old one, so consensus no longer accumulates it.

       It is the supply as of the latest coinbase, to match the ledger the
       protocol surfaces: an epoch ledger and its total currency have to
       describe the same state. *)
    Currency.Amount.Checked.if_ txn_stmt_ledger_hashes_didn't_change
      ~then_:previous_total_currency
      ~else_:txn_snark.target.total_supply_after_coinbase
  in
  let%bind `Success updated_consensus_state, consensus_state =
    with_label __LOC__ (fun () ->
        Consensus_state_hooks.next_state_checked ~constraint_constants
          ~prev_state:previous_state ~prev_state_hash:previous_state_hash
          transition total_currency )
  in
  let global_slot =
    Consensus.Data.Consensus_state.global_slot_since_genesis_var consensus_state
  in
  let supercharge_coinbase =
    Consensus.Data.Consensus_state.supercharge_coinbase_var consensus_state
  in
  let prev_pending_coinbase_root =
    previous_state |> Protocol_state.blockchain_state
    |> Blockchain_state.staged_ledger_hash
    |> Staged_ledger_hash.pending_coinbase_hash_var
  in
  let%bind genesis_state_hash =
    (*get the genesis state hash from previous state unless previous state is the genesis state itslef*)
    Protocol_state.genesis_state_hash_checked ~state_hash:previous_state_hash
      previous_state
  in
  let%bind new_pending_coinbase_hash, deleted_stack, no_coinbases_popped =
    let coinbase_receiver =
      Consensus.Data.Consensus_state.coinbase_receiver_var consensus_state
    in
    let current_stack_index =
      previous_state |> Protocol_state.blockchain_state
      |> Blockchain_state.pending_coinbase_stack_index
    in
    let next_stack_index =
      (Snark_transition.blockchain_state transition)
        .pending_coinbase_stack_index
    in
    let%bind root_after_delete, deleted_stack =
      Pending_coinbase.Checked.pop_coinbases ~constraint_constants
        prev_pending_coinbase_root ~current:current_stack_index
        ~proof_emitted:(Boolean.not txn_stmt_ledger_hashes_didn't_change)
    in
    (*If snarked ledger hash did not change (no new ledger proof) then pop_coinbases should be a no-op*)
    let%bind no_coinbases_popped =
      Pending_coinbase.Hash.equal_var root_after_delete
        prev_pending_coinbase_root
    in
    (*new stack or update one*)
    let%map new_root =
      with_label __LOC__ (fun () ->
          (*The other half of what the coinbase records: the block being
            produced asserts a height, a staged ledger and a supply, and this
            is where they are stated. The transaction snark records what its
            registers say; the two must agree when the stack is popped.*)
          let inputs = Snark_transition.blockchain_state transition in
          Pending_coinbase.Checked.add_coinbase ~constraint_constants
            root_after_delete
            (Snark_transition.pending_coinbase_update transition)
            ~coinbase_receiver ~supercharge_coinbase
            ~current:current_stack_index ~next:next_stack_index
            ~block:
              { height =
                  Consensus.Data.Consensus_state.blockchain_length_var
                    consensus_state
              ; staged_ledger_hash =
                  Ledger_hash.var_to_hash_packed
                    inputs.staged_ledger_ledger_hash
              ; total_supply = inputs.staged_total_supply
              }
            previous_state_body_hash global_slot )
    in
    (new_root, deleted_stack, no_coinbases_popped)
  in
  let previous_ledger_statement =
    (Protocol_state.blockchain_state previous_state).ledger_proof_statement
  in
  let%bind ledger_proof_statement =
    if_ txn_stmt_ledger_hashes_didn't_change ~typ:Snarked_ledger_state.typ
      ~then_:previous_ledger_statement
      ~else_:{ txn_snark with sok_digest = () }
  in
  let%bind is_base_case =
    Consensus.Data.Consensus_state.is_genesis_state_var consensus_state
  in
  let%bind pending_coinbase_hash =
    if_ is_base_case ~typ:Pending_coinbase.Hash.typ
      ~then_:prev_pending_coinbase_root ~else_:new_pending_coinbase_hash
  in
  let%bind () =
    with_label __LOC__ (fun () ->
        (*A block without a coinbase has no transactions, so it records no
          claims to check later, and leaves its parent's ledger and supply.*)
        let inputs = Snark_transition.blockchain_state transition in
        let previous_blockchain_state =
          Protocol_state.blockchain_state previous_state
        in
        let%bind same_ledger =
          Ledger_hash.equal_var inputs.staged_ledger_ledger_hash
            (Staged_ledger_hash.ledger_hash_var
               previous_blockchain_state.staged_ledger_hash )
        in
        let%bind same_supply =
          Currency.Amount.Checked.equal inputs.staged_total_supply
            previous_blockchain_state.staged_total_supply
        in
        let%bind unchanged = Boolean.(same_ledger &&& same_supply) in
        let%bind no_update =
          let b0, b1 =
            (Snark_transition.pending_coinbase_update transition).action
          in
          Boolean.((not b0) &&& not b1)
        in
        Boolean.Assert.any [ Boolean.not no_update; unchanged ] )
  in
  let%bind new_state, new_state_hash =
    let { Snark_transition.Blockchain_state_inputs.Poly
          .non_snark_staged_ledger_hash
        ; staged_ledger_ledger_hash
        ; staged_total_supply
        ; pending_coinbase_stack_index
        ; timestamp
        ; body_reference
        } =
      Snark_transition.blockchain_state transition
    in
    let t =
      Protocol_state.create_var ~previous_state_hash ~genesis_state_hash
        ~blockchain_state:
          { staged_ledger_hash =
              Staged_ledger_hash.create_var
                ~non_snark:non_snark_staged_ledger_hash
                ~ledger_hash:staged_ledger_ledger_hash ~pending_coinbase_hash
          ; staged_total_supply
          ; pending_coinbase_stack_index
          ; genesis_ledger_hash =
              Blockchain_state.genesis_ledger_hash
                (Protocol_state.blockchain_state previous_state)
          ; ledger_proof_statement
          ; timestamp
          ; body_reference
          }
        ~consensus_state
        ~constants:(Protocol_state.constants previous_state)
    in
    let%bind previous_state_hash =
      let%bind base_case_previous_state_hash =
        exists State_hash.typ
          ~compute:
            As_prover.(
              map
                (read (Typ.prover_value ()) new_state_ref)
                ~f:Protocol_state.previous_state_hash)
      in
      State_hash.if_ is_base_case ~then_:base_case_previous_state_hash
        ~else_:t.previous_state_hash
    in
    let t = { t with previous_state_hash } in
    let%map hash, _ = Protocol_state.hash_checked t in
    (t, hash)
  in
  let%bind () =
    as_prover
      As_prover.(
        let%map expected = read (Typ.prover_value ()) new_state_ref
        and proved = read State_hash.typ new_state_hash in
        Or_error.ok_exn (check_proved ~expected proved))
  in
  let%bind () =
    with_label __LOC__ (fun () ->
        State_hash.assert_equal new_state_hash expected_state_hash )
  in
  let%bind txn_snark_must_verify, success =
    let current_ledger_statement =
      (Protocol_state.blockchain_state new_state).ledger_proof_statement
    in
    let pending_coinbase_source_stack =
      Pending_coinbase.Stack.Checked.create_with deleted_stack
    in
    let%bind txn_snark_input_correct =
      let open Checked in
      (*TODO: Any assertion about the sok digest in the statement required?*)
      all
        [ statements_connected previous_ledger_statement
            current_ledger_statement
          (* The proof has to continue the total currency from where consensus
             left it, which is what makes [total_currency] above sound. *)
        ; Currency.Amount.equal_var txn_snark.source.total_supply_after_coinbase
            previous_total_currency
        ; Pending_coinbase.Stack.equal_var
            txn_snark.source.pending_coinbase_stack
            pending_coinbase_source_stack
        ; Pending_coinbase.Stack.equal_var
            txn_snark.target.pending_coinbase_stack deleted_stack
        ]
      >>= Boolean.all
    in
    let%bind nothing_changed =
      Boolean.all [ txn_stmt_ledger_hashes_didn't_change; no_coinbases_popped ]
    in
    let%bind () =
      with_label __LOC__ (fun () ->
          Boolean.Assert.any [ txn_snark_input_correct; nothing_changed ] )
    in
    let transaction_snark_should_verifiy = Boolean.not nothing_changed in
    let result = updated_consensus_state in
    let%map () =
      as_prover
        As_prover.(
          Let_syntax.(
            let%map txn_snark_input_correct =
              read Boolean.typ txn_snark_input_correct
            and nothing_changed = read Boolean.typ nothing_changed
            and no_coinbases_popped = read Boolean.typ no_coinbases_popped
            and updated_consensus_state =
              read Boolean.typ updated_consensus_state
            and result = read Boolean.typ result in
            [%log trace]
              "blockchain snark update success: $result = \
               (transaction_snark_input_correct=$transaction_snark_input_correct \
               ∨ nothing_changed \
               (no_coinbases_popped=$no_coinbases_popped)=$nothing_changed) ∧ \
               updated_consensus_state=$updated_consensus_state"
              ~metadata:
                [ ( "transaction_snark_input_correct"
                  , `Bool txn_snark_input_correct )
                ; ("nothing_changed", `Bool nothing_changed)
                ; ("updated_consensus_state", `Bool updated_consensus_state)
                ; ("result", `Bool result)
                ; ("no_coinbases_popped", `Bool no_coinbases_popped)
                ]))
    in
    (transaction_snark_should_verifiy, result)
  in
  let txn_snark_must_verify =
    match proof_level with
    | Check | No_check ->
        Boolean.false_
    | Full ->
        txn_snark_must_verify
  in
  let prev_must_verify =
    match proof_level with
    | Check | No_check ->
        Boolean.false_
    | Full ->
        Boolean.not is_base_case
  in
  let%bind () =
    with_label __LOC__ (fun () -> Boolean.Assert.any [ is_base_case; success ])
  in
  let%bind previous_blockchain_proof =
    exists (Typ.prover_value ()) ~request:(As_prover.return Prev_state_proof)
  in
  let%map txn_snark_proof =
    exists (Typ.prover_value ()) ~request:(As_prover.return Txn_snark_proof)
  in
  ( new_state_output
  , { Pickles.Inductive_rule.Previous_proof_statement.public_input =
        previous_blockchain_proof_input
    ; proof = previous_blockchain_proof
    ; proof_must_verify = prev_must_verify
    }
  , { Pickles.Inductive_rule.Previous_proof_statement.public_input = txn_snark
    ; proof = txn_snark_proof
    ; proof_must_verify = txn_snark_must_verify
    } )

module Statement = struct
  type t = Protocol_state.Value.t

  let typ =
    Data_as_hash.typ ~hash:(fun t -> (Protocol_state.hashes t).state_hash)

  let to_field_elements =
    let (Typ { value_to_fields; _ }) = typ in
    Fn.compose fst value_to_fields
end

type tag =
  ( Protocol_state.Value.t Data_as_hash.t
  , Statement.t
  , Nat.N2.n
  , Nat.N1.n )
  Pickles.Tag.t

let check w ?handler ~proof_level ~constraint_constants new_state_hash :
    unit Or_error.t =
  let open Tick in
  check
    (Fn.flip handle (wrap_handler handler w) (fun () ->
         let%bind curr =
           exists Statement.typ ~compute:(As_prover.return new_state_hash)
         in
         step ~proof_level ~constraint_constants ~logger:(Logger.create ()) curr )
    )

let rule ~proof_level ~constraint_constants transaction_snark self :
    _ Pickles.Inductive_rule.t =
  { identifier = "step"
  ; prevs = [ self; transaction_snark ]
  ; main =
      (fun { public_input = () } ->
        let x = Run.exists Statement.typ ~request:(fun () -> New_state) in
        let new_state, b1, b2 =
          Run.run_checked
            (step ~proof_level ~constraint_constants ~logger:(Logger.create ())
               x )
        in
        { previous_proof_statements = [ b1; b2 ]
        ; public_output = new_state
        ; auxiliary_output = ()
        } )
  ; feature_flags = Pickles_types.Plonk_types.Features.none_bool
  }

module type S = sig
  module Proof :
    Pickles.Proof_intf
      with type t = Nat.N2.n Pickles.Proof.t
       and type statement = Protocol_state.Value.t

  val tag : tag

  val cache_handle : Pickles.Cache_handle.t

  open Nat

  val step :
       Witness.t
    -> ( Protocol_state.Value.t * (Transaction_snark.Statement.With_sok.t * unit)
       , N2.n * (N2.n * unit)
       , N1.n * (N5.n * unit)
       , Protocol_state.Value.t
       , (unit * unit * Proof.t) Async.Deferred.t )
       Pickles.Prover.t

  val constraint_system_digests : (string * Md5_lib.t) list Lazy.t
end

let verify ts ~key = Pickles.verify (module Nat.N2) (module Statement) key ts

(** Return the constraint system for the blockchain-step circuit. *)
let step_constraint_system ~proof_level ~constraint_constants =
  let main x =
    let open Tick in
    let%map new_state, _, _ =
      step ~proof_level ~constraint_constants ~logger:(Logger.create ()) x
    in
    new_state
  in
  Tick.constraint_system ~input_typ:Statement.typ ~return_typ:Statement.typ main

let constraint_system_digests ~proof_level ~constraint_constants () =
  let digest = Tick.R1CS_constraint_system.digest in
  [ ( "blockchain-step"
    , digest (step_constraint_system ~proof_level ~constraint_constants) )
  ]

module Make (T : sig
  val tag : Transaction_snark.tag

  val constraint_constants : Genesis_constants.Constraint_constants.t

  val proof_level : Genesis_constants.Proof_level.t
end) : S = struct
  open T

  let tag, cache_handle, p, Pickles.Provers.[ step ] =
    Pickles.compile () ~cache:Cache_dir.cache
      ~public_input:(Output Statement.typ)
      ~override_wrap_domain:Pickles_base.Proofs_verified.N1
      ~auxiliary_typ:Typ.unit
      ~max_proofs_verified:(module Nat.N2)
      ~name:"blockchain-snark"
      ~choices:(fun ~self ->
        [ rule ~proof_level ~constraint_constants T.tag self ] )

  let step w ?handler new_state =
    let open Async in
    let%map (_ : Protocol_state.Value.t), (), proof =
      step ~handler:(new_state_handler new_state (wrap_handler handler w)) ()
    in
    ((), (), proof)

  let constraint_system_digests =
    lazy (constraint_system_digests ~proof_level ~constraint_constants ())

  module Proof = (val p)
end
