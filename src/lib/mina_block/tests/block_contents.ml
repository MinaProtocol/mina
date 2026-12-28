open Core_kernel
open Mina_base
open Mina_state

let precomputed_values = Lazy.force Precomputed_values.for_unit_tests

let genesis =
  Mina_block.Validated.lift (Mina_block.genesis ~precomputed_values)
  |> Mina_block.Validated.forget |> With_hash.data

(* The genesis block with [diff], and with [timestamp] if given. *)
let block ?timestamp diff =
  let body = Staged_ledger_diff.Body.create diff in
  let header = Mina_block.header genesis in
  let state = Mina_block.Header.protocol_state header in
  let blockchain_state =
    { (Protocol_state.blockchain_state state) with
      body_reference =
        Staged_ledger_diff.Body.compute_reference
          ~tag:Mina_net2.Bitswap_tag.(to_enum Body)
          (Staged_ledger_diff.Body.read_all_proofs_from_disk body)
    }
  in
  let blockchain_state =
    Option.value_map timestamp ~default:blockchain_state
      ~f:(Blockchain_state.set_timestamp blockchain_state)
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
  Mina_block.create ~header ~body

let diff ?(internal_command_statuses = []) commands : Staged_ledger_diff.t =
  { diff =
      ( { completed_works = []
        ; commands =
            List.map commands ~f:(fun data ->
                { With_status.data; status = Applied } )
        ; coinbase = Staged_ledger_diff.At_most_two.Zero
        ; internal_command_statuses
        }
      , None )
  }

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
        Account_update.Fee_payer.make ~body:Account_update.Body.Fee_payer.dummy
          ~authorization:Signature.dummy
    ; account_updates =
        Zkapp_command.Call_forest.cons
          ~signature_kind:Mina_signature_kind.Testnet account_update []
    ; memo = Signed_command_memo.empty
    }

let current = Mina_numbers.Txn_version.current

(* Check [block] both with its proofs in the proof cache and without. *)
let validate block =
  let module V = Mina_block.Validation in
  let cached = V.check_contents ~precomputed_values block in
  let stable =
    V.check_stable_contents ~precomputed_values
      ~signature_kind:Mina_signature_kind.Testnet
      ~proof_cache_db:(Proof_cache_tag.For_tests.create_db ())
      (Mina_block.read_all_proofs_from_disk block)
  in
  let error = function
    | Ok _ ->
        None
    | Error error ->
        Some (Error.to_string_hum (V.block_contents_error_to_error error))
  in
  [%test_eq: string option] (error cached) (error stable) ;
  cached

let accepts block () =
  match validate block with
  | Ok _ ->
      ()
  | Error `Invalid_body_reference ->
      failwith "invalid body reference"
  | Error (`Invalid_block_contents error) ->
      Error.raise error

let rejects_contents block ~substring () =
  match validate block with
  | Ok _ ->
      failwith "the block was accepted"
  | Error `Invalid_body_reference ->
      failwith "invalid body reference"
  | Error (`Invalid_block_contents error) ->
      let error = Error.to_string_hum error in
      if not (String.is_substring error ~substring) then
        failwithf "rejected for another reason: %s" error ()

let rejects_body_reference block () =
  match validate block with
  | Error `Invalid_body_reference ->
      ()
  | Ok _ ->
      failwith "the block was accepted"
  | Error (`Invalid_block_contents error) ->
      Error.raise error

(* What bootstrap does with a root and best tip from a peer, once their headers
   have passed verification. *)
let verify_peer_blocks ~verify ~root ~best_tip =
  let header =
    Mina_block.genesis_header ~precomputed_values
    |> Mina_block.Validation.reset_frontier_dependencies_validation
    |> Mina_block.Validation.reset_staged_ledger_diff_validation
  in
  Async.Thread_safe.block_on_async_exn (fun () ->
      Mina_block.verify_on_header ~precomputed_values
        ~verify:(fun _ -> verify header)
        { Proof_carrying_data.data = best_tip; proof = ([], root) } )

let with_another_body =
  Mina_block.create
    ~header:(Mina_block.header genesis)
    ~body:
      (Staged_ledger_diff.Body.create (diff [ command ~txn_version:current ]))

let accepts_peer_blocks () =
  let `Root _, `Best_tip _ =
    Or_error.ok_exn
      (verify_peer_blocks ~root:genesis ~best_tip:genesis ~verify:(fun header ->
           Async.Deferred.Or_error.return (`Root header, `Best_tip header) ) )
  in
  ()

let rejects_peer_blocks ~root ~best_tip () =
  match
    verify_peer_blocks ~root ~best_tip ~verify:(fun _ ->
        failwith "the headers were verified before the contents" )
  with
  | Ok _ ->
      failwith "the blocks were accepted"
  | Error error ->
      Alcotest.(check string)
        "error" "invalid body reference"
        (Error.to_string_hum error)

let last_valid_timestamp = Block_time.of_int64 Int64.max_value

let rejects_another_header () =
  let contents =
    match validate (block ~timestamp:last_valid_timestamp (diff [])) with
    | Ok contents ->
        contents
    | Error error ->
        Error.raise (Mina_block.Validation.block_contents_error_to_error error)
  in
  let header =
    Mina_block.wrap_with_hash genesis
    |> Mina_block.Validation.wrap |> Mina_block.Validation.to_header
  in
  assert (
    Exn.does_raise (fun () ->
        Mina_block.Validation.with_contents contents header ) )

let first_invalid_timestamp =
  Block_time.of_uint64 (Unsigned.UInt64.of_string "9223372036854775808")

let tests =
  let open Alcotest in
  [ test_case "accepts the genesis block" `Quick (accepts genesis)
  ; test_case "accepts a command without a fee" `Quick
      (accepts (block (diff [ command ~txn_version:current ])))
  ; test_case "accepts the last timestamp in range" `Quick
      (accepts (block ~timestamp:last_valid_timestamp (diff [])))
  ; test_case "rejects a timestamp out of range" `Quick
      (rejects_contents ~substring:"out of range"
         (block ~timestamp:first_invalid_timestamp (diff [])) )
  ; test_case "rejects an ill-formed command" `Quick
      (rejects_contents ~substring:"Ill-formed commands"
         (block
            (diff
               [ command ~txn_version:Mina_numbers.Txn_version.(succ current) ] ) ) )
  ; test_case "rejects a diff that doesn't describe transactions" `Quick
      (rejects_contents ~substring:"statuses"
         (block (diff ~internal_command_statuses:[ Applied ] [])) )
  ; test_case "rejects a body that its header doesn't commit to" `Quick
      (rejects_body_reference with_another_body)
  ; test_case "contents can't be attached to another header" `Quick
      rejects_another_header
  ; test_case "bootstrap accepts a root and best tip" `Quick accepts_peer_blocks
  ; test_case "bootstrap rejects a root with another body" `Quick
      (rejects_peer_blocks ~root:with_another_body ~best_tip:genesis)
  ; test_case "bootstrap rejects a best tip with another body" `Quick
      (rejects_peer_blocks ~root:genesis ~best_tip:with_another_body)
  ]
