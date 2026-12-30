open Async_kernel
open Core
open Mina_base
open Mina_state
open Mina_block
open Network_peer

module T = struct
  let id = "breadcrumb"

  type t =
    { validated_transition : Mina_block.Validated.t
    ; staged_ledger : Staged_ledger.t
    ; just_emitted_a_proof : bool
    ; transition_receipt_time : Time.t option
    ; staged_ledger_hash : Staged_ledger_hash.t
    ; accounts_created : Account_id.t list
    }
  [@@deriving fields]

  type 'a creator =
       validated_transition:Mina_block.Validated.t
    -> staged_ledger:Staged_ledger.t
    -> just_emitted_a_proof:bool
    -> transition_receipt_time:Time.t option
    -> accounts_created:Account_id.t list
    -> 'a

  let map_creator creator ~f ~validated_transition ~staged_ledger
      ~just_emitted_a_proof ~transition_receipt_time ~accounts_created =
    f
      (creator ~validated_transition ~staged_ledger ~just_emitted_a_proof
         ~transition_receipt_time ~accounts_created )

  let create ~validated_transition ~staged_ledger ~just_emitted_a_proof
      ~transition_receipt_time ~accounts_created =
    (* TODO This looks terrible, consider removing this in the hardfork by either
       removing staged_ledger_hash from the header or computing it consistently
       for the genesis block *)
    let staged_ledger_hash =
      if Mina_block.Validated.is_genesis validated_transition then
        Staged_ledger.hash staged_ledger
      else
        Mina_block.Validated.header validated_transition
        |> Mina_block.Header.protocol_state |> Protocol_state.blockchain_state
        |> Blockchain_state.staged_ledger_hash
    in
    { validated_transition
    ; staged_ledger
    ; just_emitted_a_proof
    ; transition_receipt_time
    ; staged_ledger_hash
    ; accounts_created
    }

  let to_yojson
      { validated_transition
      ; staged_ledger = _
      ; just_emitted_a_proof
      ; transition_receipt_time
      ; staged_ledger_hash = _
      ; accounts_created = _
      } =
    `Assoc
      [ ( "validated_transition"
        , Mina_block.Validated.to_yojson validated_transition )
      ; ("staged_ledger", `String "<opaque>")
      ; ("just_emitted_a_proof", `Bool just_emitted_a_proof)
      ; ( "transition_receipt_time"
        , `String
            (Option.value_map transition_receipt_time ~default:"<not available>"
               ~f:(Time.to_string_iso8601_basic ~zone:Time.Zone.utc) ) )
      ]
end

[%%define_locally
T.
  ( validated_transition
  , staged_ledger
  , just_emitted_a_proof
  , transition_receipt_time
  , to_yojson
  , staged_ledger_hash
  , accounts_created )]

include Allocation_functor.Make.Basic (T)

let compute_block_trace_metadata transition_with_validation =
  (* No need to compute anything if internal tracing is disabled, will be dropped anyway *)
  if not @@ Internal_tracing.is_enabled () then []
  else
    let header =
      Mina_block.header
      @@ Mina_block.Validation.block transition_with_validation
    in
    let ps = Mina_block.Header.protocol_state header in
    let cs = Mina_state.Protocol_state.consensus_state ps in
    let open Consensus.Data.Consensus_state in
    [ ( "global_slot"
      , Mina_numbers.Global_slot_since_genesis.to_yojson
        @@ global_slot_since_genesis cs )
    ; ("slot", Unsigned_extended.UInt32.to_yojson @@ curr_slot cs)
    ; ( "previous_state_hash"
      , State_hash.to_yojson @@ Mina_state.Protocol_state.previous_state_hash ps
      )
    ; ("creator", Account.key_to_yojson @@ block_creator cs)
    ; ("winner", Account.key_to_yojson @@ block_stake_winner cs)
    ; ("coinbase_receiver", Account.key_to_yojson @@ coinbase_receiver cs)
    ]

let build_or_raise ?skip_staged_ledger_verification ?transaction_pool_proxy
    ~logger ~precomputed_values ~verifier ~trust_system ~parent
    ~transition:(transition_with_validation : Mina_block.almost_valid_block)
    ~get_completed_work ~sender ~transition_receipt_time () =
  let state_hash =
    ( With_hash.hash
    @@ Mina_block.Validation.block_with_hash transition_with_validation )
      .state_hash
  in
  Internal_tracing.with_state_hash state_hash
  @@ fun () ->
  [%log internal] "Build_breadcrumb" ;
  let metadata = compute_block_trace_metadata transition_with_validation in
  [%log internal] "@block_metadata" ~metadata ;
  O1trace.thread "build_breadcrumb" (fun () ->
      let open Deferred.Let_syntax in
      match%bind
        Validation.validate_staged_ledger_diff ?skip_staged_ledger_verification
          ~get_completed_work ~logger ~precomputed_values ~verifier
          ~parent_staged_ledger:(staged_ledger parent)
          ~parent_protocol_state:
            ( parent.validated_transition |> Mina_block.Validated.header
            |> Mina_block.Header.protocol_state )
          ?transaction_pool_proxy transition_with_validation
      with
      | Ok
          ( `Just_emitted_a_proof just_emitted_a_proof
          , `Block_with_validation fully_valid_block
          , `Staged_ledger transitioned_staged_ledger
          , `Accounts_created accounts_created ) ->
          [%log internal] "Create_breadcrumb" ;
          Deferred.Result.return
            (create
               ~validated_transition:
                 (Mina_block.Validated.lift fully_valid_block)
               ~staged_ledger:transitioned_staged_ledger ~accounts_created
               ~just_emitted_a_proof ~transition_receipt_time )
      | Error `Invalid_body_reference ->
          let message = "invalid body reference" in
          let%map () =
            match sender with
            | None | Some Envelope.Sender.Local ->
                return ()
            | Some (Envelope.Sender.Remote peer) ->
                Trust_system.(
                  record trust_system logger peer
                    Actions.(Gossiped_invalid_transition, Some (message, [])))
          in
          Error `Invalid_body_reference
      | Error (`Invalid_staged_ledger_diff errors) ->
          let reasons =
            String.concat ~sep:" && "
              (List.map errors ~f:(function
                | `Incorrect_target_staged_ledger_hash ->
                    "staged ledger hash"
                | `Incorrect_target_snarked_ledger_hash ->
                    "snarked ledger hash"
                | `Incorrect_protocol_state e ->
                    "protocol state (" ^ Error.to_string_hum e ^ ")" ) )
          in
          let message = "invalid staged ledger diff: incorrect " ^ reasons in
          let%map () =
            match sender with
            | None | Some Envelope.Sender.Local ->
                return ()
            | Some (Envelope.Sender.Remote peer) ->
                Trust_system.(
                  record trust_system logger peer
                    Actions.(Gossiped_invalid_transition, Some (message, [])))
          in
          Error (`Invalid_staged_ledger_hash (Error.of_string message))
      | Error (`Staged_ledger_application_failed staged_ledger_error) ->
          let%map () =
            match sender with
            | None | Some Envelope.Sender.Local ->
                return ()
            | Some (Envelope.Sender.Remote peer) ->
                let error_string =
                  Staged_ledger.Staged_ledger_error.to_string
                    staged_ledger_error
                in
                let make_actions action =
                  ( action
                  , Some
                      ( "Staged_ledger error: $error"
                      , [ ("error", `String error_string) ] ) )
                in
                let open Trust_system.Actions in
                (* TODO : refine these actions (#2375) *)
                let open Staged_ledger.Pre_diff_info.Error in
                with_return (fun { return } ->
                    let action =
                      match staged_ledger_error with
                      | Couldn't_reach_verifier _ ->
                          return Deferred.unit
                      | Invalid_proofs _ ->
                          make_actions Sent_invalid_proof
                      | Pre_diff (Verification_failed _) ->
                          make_actions Sent_invalid_signature_or_proof
                      | Pre_diff _
                      | Non_zero_fee_excess _
                      | Insufficient_work _
                      | Mismatched_statuses _
                      | Invalid_public_key _
                      | ZkApps_exceed_limit _
                      | Unexpected _ ->
                          make_actions Gossiped_invalid_transition
                    in
                    Trust_system.record trust_system logger peer action )
          in
          Error
            (`Invalid_staged_ledger_diff
              (Staged_ledger.Staged_ledger_error.to_error staged_ledger_error)
              ) )

let build ?skip_staged_ledger_verification ?transaction_pool_proxy ~logger
    ~precomputed_values ~verifier ~trust_system ~parent
    ~(transition : Mina_block.almost_valid_block) ~get_completed_work ~sender
    ~transition_receipt_time () =
  match%map.Deferred
    Monitor.try_with ~here:[%here] ~extract_exn:true ~rest:`Log (fun () ->
        build_or_raise ?skip_staged_ledger_verification ?transaction_pool_proxy
          ~logger ~precomputed_values ~verifier ~trust_system ~parent
          ~transition ~get_completed_work ~sender ~transition_receipt_time () )
  with
  | Ok result ->
      result
  | Error exn ->
      [%log error] "Exception while building the breadcrumb for $state_hash"
        ~metadata:
          [ ( "state_hash"
            , State_hash.to_yojson
                (State_hash.With_state_hashes.state_hash
                   (Mina_block.Validation.block_with_hash transition) ) )
          ; ("exn", Error_json.error_to_yojson (Error.of_exn exn))
          ] ;
      Error (`Fatal_error exn)

let block_with_hash =
  Fn.compose Mina_block.Validated.forget validated_transition

let block = Fn.compose With_hash.data block_with_hash

let state_hash = Fn.compose Mina_block.Validated.state_hash validated_transition

let protocol_state b =
  b |> block |> Mina_block.header |> Mina_block.Header.protocol_state

let protocol_state_with_hashes breadcrumb =
  breadcrumb |> validated_transition |> Mina_block.Validated.forget
  |> With_hash.map ~f:(Fn.compose Header.protocol_state Mina_block.header)

let consensus_state = Fn.compose Protocol_state.consensus_state protocol_state

let consensus_state_with_hashes breadcrumb =
  breadcrumb |> block_with_hash
  |> With_hash.map ~f:(fun block ->
         block |> Mina_block.header |> Mina_block.Header.protocol_state
         |> Protocol_state.consensus_state )

let parent_hash b = b |> protocol_state |> Protocol_state.previous_state_hash

let mask = Fn.compose Staged_ledger.ledger staged_ledger

let equal breadcrumb1 breadcrumb2 =
  State_hash.equal (state_hash breadcrumb1) (state_hash breadcrumb2)

let compare breadcrumb1 breadcrumb2 =
  State_hash.compare (state_hash breadcrumb1) (state_hash breadcrumb2)

let hash = Fn.compose State_hash.hash state_hash

let name t =
  Visualization.display_prefix_of_string @@ State_hash.to_base58_check
  @@ state_hash t

type display =
  { state_hash : string
  ; blockchain_state : Blockchain_state.display
  ; consensus_state : Consensus.Data.Consensus_state.display
  ; parent : string
  }
[@@deriving yojson]

let display t =
  let protocol_state =
    t |> block |> Mina_block.header |> Mina_block.Header.protocol_state
  in
  let blockchain_state =
    Blockchain_state.display (Protocol_state.blockchain_state protocol_state)
  in
  let consensus_state = Protocol_state.consensus_state protocol_state in
  let parent =
    t |> parent_hash |> State_hash.to_base58_check
    |> Visualization.display_prefix_of_string
  in
  { state_hash = name t
  ; blockchain_state
  ; consensus_state = Consensus.Data.Consensus_state.display consensus_state
  ; parent
  }

module For_tests = struct
  open Currency
  open Signature_lib

  (* Generate valid payments for each blockchain state by having
     each user send a payment of one coin to another random
     user if they have at least one coin*)
  let gen_payments ~send_to_random_pk staged_ledger accounts_with_secret_keys :
      Signed_command.With_valid_signature.t Sequence.t =
    let account_ids =
      List.map accounts_with_secret_keys ~f:(fun (_, account) ->
          Account.identifier account )
    in
    (* One transaction is sent to a random address to make sure generated block
       contains a transaction to new account, not only to existing *)
    let random_pk =
      lazy
        ( Private_key.create () |> Public_key.of_private_key_exn
        |> Public_key.compress )
    in
    Sequence.filter_map (accounts_with_secret_keys |> Sequence.of_list)
      ~f:(fun (sender_sk, sender_account) ->
        let open Option.Let_syntax in
        let%bind sender_sk = sender_sk in
        let sender_keypair = Keypair.of_private_key_exn sender_sk in
        let token = sender_account.token_id in
        (* Send some transactions to the new accounts *)
        let%bind receiver_pk =
          if send_to_random_pk && not (Lazy.is_val random_pk) then
            Some (Lazy.force random_pk)
          else
            account_ids
            |> List.filter
                 ~f:(Fn.compose (Token_id.equal token) Account_id.token_id)
            |> List.random_element >>| Account_id.public_key
        in
        let nonce =
          let ledger = Staged_ledger.ledger staged_ledger in
          let status, account_location =
            Mina_ledger.Ledger.get_or_create_account ledger
              (Account.identifier sender_account)
              sender_account
            |> Or_error.ok_exn
          in
          assert ([%equal: [ `Existed | `Added ]] status `Existed) ;
          (Option.value_exn (Mina_ledger.Ledger.get ledger account_location))
            .nonce
        in
        let send_amount = Currency.Amount.of_nanomina_int_exn 1_000_000_001 in
        let sender_account_amount =
          sender_account.Account.balance |> Currency.Balance.to_amount
        in
        let%map _ = Currency.Amount.sub sender_account_amount send_amount in
        let sender_pk = Account.public_key sender_account in
        let payload : Signed_command.Payload.t =
          Signed_command.Payload.create ~fee:Fee.zero ~fee_payer_pk:sender_pk
            ~nonce ~valid_until:None ~memo:Signed_command_memo.dummy
            ~body:(Payment { receiver_pk; amount = send_amount })
        in
        Signed_command.sign ~signature_kind:Testnet sender_keypair payload )

  let gen ?(logger = Logger.null ()) ?(send_to_random_pk = false)
      ?(include_snark_work = false) ?(map_blockchain_state = Fn.id)
      ~(precomputed_values : Precomputed_values.t) ~verifier
      ?(trust_system = Trust_system.null ()) ~accounts_with_secret_keys () :
      (t -> t Deferred.t) Quickcheck.Generator.t =
    let open Quickcheck.Let_syntax in
    let%bind slot_advancement = Int.gen_incl 1 10 in
    let%bind make_next_consensus_state =
      Consensus_state_hooks.For_tests.gen_consensus_state ~slot_advancement
        ~constants:precomputed_values.consensus_constants
    in
    let zkapp_cmd_limit = None in
    let%map supercharge_coinbase = Quickcheck.Generator.bool in
    fun parent_breadcrumb ->
      let open Deferred.Let_syntax in
      let parent_staged_ledger = staged_ledger parent_breadcrumb in
      let transactions =
        gen_payments ~send_to_random_pk parent_staged_ledger
          accounts_with_secret_keys
        |> Sequence.map ~f:(fun x -> User_command.Signed_command x)
      in
      let _, largest_account =
        List.max_elt accounts_with_secret_keys
          ~compare:(fun (_, acc1) (_, acc2) -> Account.compare acc1 acc2)
        |> Option.value_exn
      in
      let largest_account_public_key = Account.public_key largest_account in
      let get_completed_work stmts =
        let prover =
          if include_snark_work then largest_account_public_key
          else
            (* The fee can't create this key's account, so the work is never
               included. *)
            let { Keypair.public_key; _ } = Keypair.create () in
            Public_key.compress public_key
        in
        Some
          (Transaction_snark_work.Checked.create_unsafe
             { fee = Fee.of_nanomina_int_exn 1
             ; proofs =
                 One_or_two.map stmts ~f:(fun statement ->
                     Ledger_proof.Cached.create ~statement
                       ~sok_digest:Sok_message.Digest.default
                       ~proof:(Lazy.force Proof.For_tests.transaction_dummy_tag) )
             ; prover
             } )
      in
      let current_state_view, state_and_body_hash, snarked_up_to_height =
        let prev_state =
          parent_breadcrumb |> block |> Mina_block.header
          |> Mina_block.Header.protocol_state
        in
        let prev_state_hashes = Protocol_state.hashes prev_state in
        let current_state_view =
          Protocol_state.body prev_state |> Protocol_state.Body.view
        in
        ( current_state_view
        , ( prev_state_hashes.state_hash
          , Option.value_exn prev_state_hashes.state_body_hash )
        , Mina_state.Blockchain_state.blockchain_snarked_up_to_height
            (Protocol_state.blockchain_state prev_state) )
      in
      let current_global_slot =
        Mina_numbers.Global_slot_since_genesis.add
          current_state_view.global_slot_since_genesis
          (Mina_numbers.Global_slot_span.of_int slot_advancement)
      in
      let coinbase_receiver = largest_account_public_key in
      let staged_ledger_diff, _invalid_txns =
        Staged_ledger.create_diff parent_staged_ledger ~logger
          ~global_slot:current_global_slot
          ~constraint_constants:precomputed_values.constraint_constants
          ~coinbase_receiver ~current_state_view ~supercharge_coinbase
          ~transactions_by_fee:transactions ~get_completed_work ~zkapp_cmd_limit
        |> Result.map_error ~f:Staged_ledger.Pre_diff_info.Error.to_error
        |> Or_error.ok_exn
      in
      let body =
        Mina_block.Body.create @@ Staged_ledger_diff.forget staged_ledger_diff
      in
      let%bind ( `Ledger_proof ledger_proof_opt
               , `Staged_ledger transitioned_staged_ledger
               , `Accounts_created _
               , `Pending_coinbase_update _
               , `Staged_total_supply staged_total_supply ) =
        match%bind
          Staged_ledger.apply_diff_unchecked parent_staged_ledger
            ~global_slot:current_global_slot ~coinbase_receiver ~logger
            staged_ledger_diff
            ~constraint_constants:precomputed_values.constraint_constants
            ~current_state_view ~state_and_body_hash ~supercharge_coinbase
            ~zkapp_cmd_limit_hardcap:
              precomputed_values.genesis_constants.zkapp_cmd_limit_hardcap
            ~signature_kind:Testnet ~snarked_up_to_height
        with
        | Ok r ->
            return r
        | Error e ->
            failwith (Staged_ledger.Staged_ledger_error.to_string e)
      in
      let previous_protocol_state =
        parent_breadcrumb |> block |> Mina_block.header
        |> Mina_block.Header.protocol_state
      in
      let previous_ledger_proof_stmt =
        previous_protocol_state |> Protocol_state.blockchain_state
        |> Blockchain_state.ledger_proof_statement
      in
      let ledger_proof_statement =
        Option.value_map ledger_proof_opt ~f:Ledger_proof.Cached.statement
          ~default:previous_ledger_proof_stmt
      in
      let total_currency =
        match ledger_proof_opt with
        | Some proof ->
            (Ledger_proof.Cached.statement proof).target
              .total_supply_after_coinbase
        | None ->
            Consensus.Data.Consensus_state.total_currency
              (Protocol_state.consensus_state previous_protocol_state)
      in
      let genesis_ledger_hash =
        previous_protocol_state |> Protocol_state.blockchain_state
        |> Blockchain_state.genesis_ledger_hash
      in
      let staged_ledger_hash = Staged_ledger.hash transitioned_staged_ledger in
      let next_blockchain_state =
        Blockchain_state.create_value
          ~timestamp:(Block_time.now @@ Block_time.Controller.basic ~logger)
          ~staged_ledger_hash ~staged_total_supply
          ~pending_coinbase_stack_index:
            ( Staged_ledger.pending_coinbase_collection
                transitioned_staged_ledger
            |> Pending_coinbase.current_index )
          ~genesis_ledger_hash
          ~body_reference:
            ( Body.compute_reference ~tag:Mina_net2.Bitswap_tag.(to_enum Body)
            @@ Body.read_all_proofs_from_disk body )
          ~ledger_proof_statement
        |> map_blockchain_state
      in
      let previous_state_hashes =
        Protocol_state.hashes previous_protocol_state
      in
      let consensus_state =
        make_next_consensus_state
          ~snarked_ledger_hash:
            (Blockchain_state.snarked_ledger_hash next_blockchain_state)
          ~previous_protocol_state:
            With_hash.
              { data = previous_protocol_state; hash = previous_state_hashes }
          ~coinbase_receiver ~supercharge_coinbase ~total_currency
      in
      let genesis_state_hash =
        Protocol_state.genesis_state_hash
          ~state_hash:(Some previous_state_hashes.state_hash)
          previous_protocol_state
      in
      let protocol_state =
        Protocol_state.create_value ~genesis_state_hash
          ~previous_state_hash:previous_state_hashes.state_hash
          ~blockchain_state:next_blockchain_state ~consensus_state
          ~constants:(Protocol_state.constants previous_protocol_state)
      in
      let next_block =
        let header =
          Mina_block.Header.create ~protocol_state
            ~protocol_state_proof:(Lazy.force Proof.blockchain_dummy)
            ~delta_block_chain_proof:(previous_state_hashes.state_hash, [])
            ()
        in
        (* We manually created a validated an block *)
        let block =
          { With_hash.hash = Protocol_state.hashes protocol_state
          ; data = Mina_block.create ~header ~body
          }
        in
        Mina_block.Validated.unsafe_of_trusted_block
          ~delta_block_chain_proof:
            (Mina_stdlib.Nonempty_list.singleton
               previous_state_hashes.state_hash )
          (`This_block_is_trusted_to_be_safe block)
      in
      let transition_receipt_time = Some (Time.now ()) in
      match%map
        build ~logger ~precomputed_values ~trust_system ~verifier
          ~get_completed_work:(Fn.const None) ~parent:parent_breadcrumb
          ~transition:
            ( next_block |> Mina_block.Validated.remember
            |> Validation.reset_staged_ledger_diff_validation )
          ~sender:None ~skip_staged_ledger_verification:`All
          ~transition_receipt_time ()
      with
      | Ok new_breadcrumb ->
          [%log info]
            ~metadata:
              [ ("state_hash", state_hash new_breadcrumb |> State_hash.to_yojson)
              ]
            "Producing a breadcrumb with hash: $state_hash" ;
          new_breadcrumb
      | Error (`Fatal_error exn) ->
          raise exn
      | Error (`Invalid_staged_ledger_diff e) ->
          failwithf !"Invalid staged ledger diff: %{sexp:Error.t}" e ()
      | Error (`Invalid_staged_ledger_hash e) ->
          failwithf !"Invalid staged ledger hash: %{sexp:Error.t}" e ()
      | Error `Invalid_body_reference ->
          failwith "Invalid body reference"

  let gen_non_deferred ?logger ~precomputed_values ~verifier ?trust_system
      ~accounts_with_secret_keys () =
    let open Quickcheck.Generator.Let_syntax in
    let%map make_deferred =
      gen ?logger ~verifier ~precomputed_values ?trust_system
        ~accounts_with_secret_keys ()
    in
    fun x -> Async.Thread_safe.block_on_async_exn (fun () -> make_deferred x)

  let gen_seq ?logger ?include_snark_work ~precomputed_values ~verifier
      ?trust_system ~accounts_with_secret_keys n =
    let open Quickcheck.Generator.Let_syntax in
    let gen_list =
      List.gen_with_length n
        (gen ?logger ?include_snark_work ~precomputed_values ~verifier
           ?trust_system ~accounts_with_secret_keys () )
    in
    let%map breadcrumbs_constructors = gen_list in
    fun root ->
      let open Deferred.Let_syntax in
      let%map _, ls =
        Deferred.List.fold breadcrumbs_constructors ~init:(root, [])
          ~f:(fun (previous, acc) make_breadcrumb ->
            let%map breadcrumb = make_breadcrumb previous in
            (breadcrumb, breadcrumb :: acc) )
      in
      List.rev ls

  let build_fail ?skip_staged_ledger_verification:_ ~logger:_
      ~precomputed_values:_ ~verifier:_ ~trust_system:_ ~parent:_ ~transition:_
      ~sender:_ ~transition_receipt_time:_ () :
      ( t
      , [> `Fatal_error of exn
        | `Invalid_staged_ledger_diff of Core_kernel.Error.t
        | `Invalid_staged_ledger_hash of Core_kernel.Error.t ] )
      result
      Async_kernel.Deferred.t =
    Deferred.return
      (Error (`Fatal_error (failwith "deliberately failing for unit tests")))
end
