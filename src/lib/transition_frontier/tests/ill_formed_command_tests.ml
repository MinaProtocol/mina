open Async
open Core
open Mina_base
open Mina_state

let%test_module "Building on a block with a command that may be ill-formed" =
  ( module struct
    let logger = Logger.null ()

    let precomputed_values = Lazy.force Precomputed_values.for_unit_tests

    let verifier =
      Async.Thread_safe.block_on_async_exn (fun () ->
          Verifier.For_tests.default
            ~constraint_constants:precomputed_values.constraint_constants
            ~logger ~proof_level:precomputed_values.proof_level () )

    let gen_frontier_and_chain =
      Transition_frontier.For_tests.gen_with_branch ~precomputed_values
        ~verifier ~max_length:2 ~frontier_size:1 ~branch_size:1 ()

    (* A command with no fee, setting a verification key permission for
       [txn_version]. *)
    let command ~txn_version =
      let account_update : Account_update.t =
        Account_update.with_aux
          ~body:
            { Account_update.Body.dummy with
              update =
                { Account_update.Update.dummy with
                  permissions =
                    Set
                      { Permissions.user_default with
                        set_verification_key = (Signature, txn_version)
                      }
                }
            }
          ~authorization:(Control.Poly.Signature Signature.dummy)
      in
      User_command.Zkapp_command
        { Zkapp_command.Poly.fee_payer =
            Account_update.Fee_payer.make
              ~body:Account_update.Body.Fee_payer.dummy
              ~authorization:Signature.dummy
        ; account_updates =
            Zkapp_command.Call_forest.cons
              ~signature_kind:Mina_signature_kind.Testnet account_update []
        ; memo = Signed_command_memo.empty
        }

    (* [block] with [command] as its only command. *)
    let with_command block command =
      let body =
        Staged_ledger_diff.Body.create
          { diff =
              ( { completed_works = []
                ; commands =
                    [ { With_status.data = command; status = Applied } ]
                ; coinbase = Staged_ledger_diff.At_most_two.Zero
                ; internal_command_statuses = []
                }
              , None )
          }
      in
      let header = Mina_block.header block in
      let state = Mina_block.Header.protocol_state header in
      let blockchain_state =
        { (Protocol_state.blockchain_state state) with
          body_reference =
            Staged_ledger_diff.Body.compute_reference
              ~tag:Mina_net2.Bitswap_tag.(to_enum Body)
              (Staged_ledger_diff.Body.read_all_proofs_from_disk body)
        }
      in
      let protocol_state =
        Protocol_state.create_value
          ~previous_state_hash:(Protocol_state.previous_state_hash state)
          ~genesis_state_hash:(Protocol_state.genesis_state_hash state)
          ~blockchain_state
          ~consensus_state:(Protocol_state.consensus_state state)
          ~constants:(Protocol_state.constants state)
      in
      let header =
        Mina_block.Header.create ~protocol_state
          ~protocol_state_proof:(Mina_block.Header.protocol_state_proof header)
          ~delta_block_chain_proof:
            (Mina_block.Header.delta_block_chain_proof header)
          ()
      in
      { With_hash.data = Mina_block.create ~header ~body
      ; hash = Protocol_state.hashes protocol_state
      }

    (* Build on the parent of a generated block, with [command] as the only
       command, as catchup does. *)
    let build_error command =
      let error = ref None in
      Quickcheck.test ~trials:1 gen_frontier_and_chain
        ~f:(fun (frontier, chain) ->
          Thread_safe.block_on_async_exn (fun () ->
              let block = List.hd_exn chain in
              let parent =
                Transition_frontier.find frontier
                  (Transition_frontier.Breadcrumb.parent_hash block)
                |> Option.value_exn
              in
              let _, validation =
                Transition_frontier.Breadcrumb.validated_transition block
                |> Mina_block.Validated.remember
                |> Mina_block.Validation.reset_staged_ledger_diff_validation
              in
              let%map built =
                Transition_frontier.Breadcrumb.build ~logger ~precomputed_values
                  ~verifier ~trust_system:(Trust_system.null ()) ~parent
                  ~transition:
                    ( with_command
                        (Transition_frontier.Breadcrumb.block block)
                        command
                    , validation )
                  ~get_completed_work:(Fn.const None) ~sender:None
                  ~skip_staged_ledger_verification:`Proofs
                  ~transition_receipt_time:None ()
              in
              error :=
                Some
                  ( match built with
                  | Ok _ ->
                      failwith "the build succeeded"
                  | Error `Invalid_body_reference ->
                      failwith "the body reference is wrong"
                  | Error (`Fatal_error exn) ->
                      raise exn
                  | Error
                      ( `Invalid_staged_ledger_diff error
                      | `Invalid_staged_ledger_hash error ) ->
                      Error.to_string_hum error ) ) ) ;
      Option.value_exn !error

    let ill_formed =
      "invalid staged ledger diff: incorrect commands (Set verification-key \
       permission is updated to an incompatible version)"

    let%test_unit "an ill-formed command makes the block invalid" =
      [%test_eq: string]
        (build_error
           (command ~txn_version:Mina_numbers.Txn_version.(succ current)) )
        ill_formed

    let%test_unit "a command without a fee isn't ill-formed" =
      assert (
        not
          (String.is_substring ~substring:"incorrect commands"
             (build_error
                (command ~txn_version:Mina_numbers.Txn_version.current) ) ) )
  end )
