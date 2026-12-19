open Async_kernel
open Core_kernel
open Mina_base
open Mina_state

(* TODO: this may be re-done with the new body header split *)

(* By redefining a type alias in this module, and then rewriting that type alias in
   the signature of the type module before it is included, we effectively obscure the
   underlying type definition from external code (since the type module is not directly
   exported from this library). It is important to hide this specific type externally,
   as otherwise external code using the library could just freely manipulate the
   validation state without using this library as intended. *)
include module type of Validation_types

module type CONTEXT = sig
  val logger : Logger.t

  val constraint_constants : Genesis_constants.Constraint_constants.t

  val consensus_constants : Consensus.Constants.t
end

val validation :
     ('a, 'b, 'c, 'd, 'e, 'f, 'g, 'h) with_block
  -> ('a, 'b, 'c, 'd, 'e, 'f, 'g, 'h) t

val header_with_hash : _ with_header -> Header.with_hash

val block_with_hash : _ with_block -> Block.with_hash

val block : _ with_block -> Block.t

val header : _ with_header -> Header.t

(** The header of a block. Its validation doesn't cover any contents, so
    [with_body] can't attach an unchecked body to it as a checked one. *)
val to_header :
     ('a, 'b, 'c, 'd, 'e, 'f, 'g, _) with_block
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'g
     , [ `Block_contents ] * unit Mina_stdlib.Truth.false_t )
     with_header

val wrap : Block.with_hash -> fully_invalid_with_block

val wrap_header : Header.with_hash -> fully_invalid_with_header

val validate_time_received :
     precomputed_values:Precomputed_values.t
  -> time_received:Block_time.t
  -> ( [ `Time_received ] * unit Mina_stdlib.Truth.false_t
     , 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_header
  -> ( ( [ `Time_received ] * unit Mina_stdlib.Truth.true_t
       , 'a
       , 'b
       , 'c
       , 'd
       , 'e
       , 'f
       , 'h )
       with_header
     , [> `Invalid_time_received of [ `Too_early | `Too_late of int64 ] ] )
     Result.t

val skip_time_received_validation :
     [ `This_block_was_not_received_via_gossip ]
  -> ( [ `Time_received ] * unit Mina_stdlib.Truth.false_t
     , 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_header
  -> ( [ `Time_received ] * unit Mina_stdlib.Truth.true_t
     , 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_header

val validate_genesis_protocol_state_block :
     genesis_state_hash:State_hash.t
  -> ( 'a
     , [ `Genesis_state ] * unit Mina_stdlib.Truth.false_t
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_block
  -> ( ( 'a
       , [ `Genesis_state ] * unit Mina_stdlib.Truth.true_t
       , 'b
       , 'c
       , 'd
       , 'e
       , 'f
       , 'h )
       with_block
     , [> `Invalid_genesis_protocol_state ] )
     Result.t

val validate_genesis_protocol_state :
     genesis_state_hash:State_hash.t
  -> ( 'a
     , [ `Genesis_state ] * unit Mina_stdlib.Truth.false_t
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_header
  -> ( ( 'a
       , [ `Genesis_state ] * unit Mina_stdlib.Truth.true_t
       , 'b
       , 'c
       , 'd
       , 'e
       , 'f
       , 'h )
       with_header
     , [> `Invalid_genesis_protocol_state ] )
     Result.t

val skip_genesis_protocol_state_validation :
     [ `This_block_was_generated_internally ]
  -> ( 'a
     , [ `Genesis_state ] * unit Mina_stdlib.Truth.false_t
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_block
  -> ( 'a
     , [ `Genesis_state ] * unit Mina_stdlib.Truth.true_t
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_block

val reset_genesis_protocol_state_validation :
     ( 'a
     , [ `Genesis_state ] * unit Mina_stdlib.Truth.true_t
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_block
  -> ( 'a
     , [ `Genesis_state ] * unit Mina_stdlib.Truth.false_t
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_block

val validate_proofs :
     verifier:Verifier.t
  -> genesis_state_hash:State_hash.t
  -> ( 'a
     , 'b
     , [ `Proof ] * unit Mina_stdlib.Truth.false_t
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_header
     list
  -> ( ( 'a
       , 'b
       , [ `Proof ] * unit Mina_stdlib.Truth.true_t
       , 'c
       , 'd
       , 'e
       , 'f
       , 'h )
       with_header
       list
     , [> `Invalid_proof of Error.t | `Verifier_error of Error.t ] )
     Deferred.Result.t

val validate_single_proof :
     verifier:Verifier.t
  -> genesis_state_hash:State_hash.t
  -> ( 'a
     , 'b
     , [ `Proof ] * unit Mina_stdlib.Truth.false_t
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_header
  -> ( ( 'a
       , 'b
       , [ `Proof ] * unit Mina_stdlib.Truth.true_t
       , 'c
       , 'd
       , 'e
       , 'f
       , 'h )
       with_header
     , [> `Invalid_proof of Error.t | `Verifier_error of Error.t ] )
     Deferred.Result.t

val skip_proof_validation :
     [ `This_block_was_generated_internally ]
  -> ( 'a
     , 'b
     , [ `Proof ] * unit Mina_stdlib.Truth.false_t
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_block
  -> ( 'a
     , 'b
     , [ `Proof ] * unit Mina_stdlib.Truth.true_t
     , 'c
     , 'd
     , 'e
     , 'f
     , 'h )
     with_block

val extract_delta_block_chain_witness :
     ( 'a
     , 'b
     , 'c
     , [ `Delta_block_chain ]
       * State_hash.t Mina_stdlib.Nonempty_list.t Mina_stdlib.Truth.true_t
     , 'd
     , 'e
     , 'f
     , 'h )
     t
  -> State_hash.t Mina_stdlib.Nonempty_list.t

val validate_delta_block_chain :
     ( 'a
     , 'b
     , 'c
     , [ `Delta_block_chain ]
       * State_hash.t Mina_stdlib.Nonempty_list.t Mina_stdlib.Truth.false_t
     , 'd
     , 'e
     , 'f
     , 'h )
     with_header
  -> ( ( 'a
       , 'b
       , 'c
       , [ `Delta_block_chain ]
         * State_hash.t Mina_stdlib.Nonempty_list.t Mina_stdlib.Truth.true_t
       , 'd
       , 'e
       , 'f
       , 'h )
       with_header
     , [> `Invalid_delta_block_chain_proof ] )
     Result.t

val skip_delta_block_chain_validation :
     [ `This_block_was_not_received_via_gossip ]
  -> ( 'a
     , 'b
     , 'c
     , [ `Delta_block_chain ]
       * State_hash.t Mina_stdlib.Nonempty_list.t Mina_stdlib.Truth.false_t
     , 'd
     , 'e
     , 'f
     , 'h )
     with_header
  -> ( 'a
     , 'b
     , 'c
     , [ `Delta_block_chain ]
       * State_hash.t Mina_stdlib.Nonempty_list.t Mina_stdlib.Truth.true_t
     , 'd
     , 'e
     , 'f
     , 'h )
     with_header

val validate_frontier_dependencies :
     to_header:('a -> Header.t)
  -> context:(module CONTEXT)
  -> root_consensus_state:
       Consensus.Data.Consensus_state.Value.t State_hash.With_state_hashes.t
  -> is_block_in_frontier:(Frozen_ledger_hash.t -> bool)
  -> ('a, State_hash.State_hashes.t) With_hash.t
     * ( 'b
       , 'c
       , 'd
       , 'e
       , [ `Frontier_dependencies ] * unit Mina_stdlib.Truth.false_t
       , 'f
       , 'g
       , 'h )
       t
  -> ( ('a, State_hash.State_hashes.t) With_hash.t
       * ( 'b
         , 'c
         , 'd
         , 'e
         , [ `Frontier_dependencies ] * unit Mina_stdlib.Truth.true_t
         , 'f
         , 'g
         , 'h )
         t
     , [> `Already_in_frontier
       | `Not_selected_over_frontier_root
       | `Parent_missing_from_frontier ] )
     Result.t

val skip_frontier_dependencies_validation :
     [ `This_block_belongs_to_a_detached_subtree
     | `This_block_was_loaded_from_persistence ]
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , [ `Frontier_dependencies ] * unit Mina_stdlib.Truth.false_t
     , 'e
     , 'f
     , 'h )
     with_block
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , [ `Frontier_dependencies ] * unit Mina_stdlib.Truth.true_t
     , 'e
     , 'f
     , 'h )
     with_block

val reset_frontier_dependencies_validation :
     'g
     * ( 'a
       , 'b
       , 'c
       , 'd
       , [ `Frontier_dependencies ] * unit Mina_stdlib.Truth.true_t
       , 'e
       , 'f
       , 'h )
       t
  -> 'g
     * ( 'a
       , 'b
       , 'c
       , 'd
       , [ `Frontier_dependencies ] * unit Mina_stdlib.Truth.false_t
       , 'e
       , 'f
       , 'h )
       t

(** Rebuild the protocol state of a block from its parent and the result of
    applying its staged ledger diff, and check that the block's protocol
    state matches it. [ledger_proof_statement] is the statement of the ledger
    proof emitted by applying the diff, if any. Only the inputs private to the
    block producer, and the timestamp, are taken from the block (see
    [Consensus.Hooks.expected_protocol_state]). On a mismatch, the error lists
    the paths of the differing fields.
*)
val check_protocol_state :
     logger:Logger.t
  -> constraint_constants:Genesis_constants.Constraint_constants.t
  -> parent_protocol_state:Protocol_state.Value.t
  -> parent_state_hash:State_hash.t
  -> ledger_proof_statement:Mina_state.Snarked_ledger_state.t option
  -> staged_ledger_hash:Staged_ledger_hash.t
  -> body_reference:Consensus.Body_reference.t
  -> Protocol_state.Value.t
  -> unit Or_error.t

(** Whether [body] is the body that [header] commits to. *)
val body_matches_reference :
  header:Header.t -> Staged_ledger_diff.Body.Stable.Latest.t -> bool

(** Check everything about a block that depends only on the block itself:
    - its header commits to its body;
    - its timestamp is in range;
    - its staged ledger diff describes a list of transactions;
    - its commands are well-formed, except that a fee under the minimum is
      allowed. The minimum fee is each node's own policy for the commands that
      it relays.
*)
val validate_block_contents :
     precomputed_values:Precomputed_values.t
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'g
     , [ `Block_contents ] * unit Mina_stdlib.Truth.false_t )
     with_block
  -> ( ( 'a
       , 'b
       , 'c
       , 'd
       , 'e
       , 'f
       , 'g
       , [ `Block_contents ] * unit Mina_stdlib.Truth.true_t )
       with_block
     , [> `Invalid_body_reference | `Invalid_block_contents of Error.t ] )
     Result.t

(** The contents of a block that passed the checks of [check_contents]. They
    don't need a valid header, so they can be made before verifying its proof. *)
type checked_contents

(** Check everything about a block that depends only on the block itself:
    - its header commits to its body;
    - its timestamp is in range;
    - its staged ledger diff describes a list of transactions;
    - its commands are well-formed, except that a fee under the minimum is
      allowed. The minimum fee is each node's own policy for the commands that
      it relays.
*)
val check_contents :
     precomputed_values:Precomputed_values.t
  -> Block.t
  -> ( checked_contents
     , [> `Invalid_body_reference | `Invalid_block_contents of Error.t ] )
     Result.t

(** [check_contents] for a block whose proofs aren't in the proof cache. They
    are only written to it once the contents are attached to a header. *)
val check_stable_contents :
     precomputed_values:Precomputed_values.t
  -> signature_kind:Mina_signature_kind.t
  -> proof_cache_db:Proof_cache_tag.cache_db
  -> Block.Stable.Latest.t
  -> ( checked_contents
     , [> `Invalid_body_reference | `Invalid_block_contents of Error.t ] )
     Result.t

(** Attach checked contents to the header that they were checked with. Raises if
    they were checked with a different one. *)
val with_contents :
     checked_contents
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'g
     , [ `Block_contents ] * unit Mina_stdlib.Truth.false_t )
     with_header
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , 'g
     , [ `Block_contents ] * unit Mina_stdlib.Truth.true_t )
     with_block

val block_contents_error_to_error :
  [< `Invalid_body_reference | `Invalid_block_contents of Error.t ] -> Error.t

val validate_staged_ledger_diff :
     ?skip_staged_ledger_verification:[ `All | `Proofs ]
  -> logger:Logger.t
  -> get_completed_work:
       (   Transaction_snark_work.Statement.t
        -> Transaction_snark_work.Checked.t option )
  -> precomputed_values:Genesis_proof.t
  -> verifier:Verifier.t
  -> parent_staged_ledger:Staged_ledger.t
  -> parent_protocol_state:Protocol_state.Value.t
  -> ?transaction_pool_proxy:Staged_ledger.transaction_pool_proxy
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.false_t
     , 'f
     , 'h )
     with_block
  -> ( [ `Just_emitted_a_proof of bool ]
       * [ `Block_with_validation of
           ( 'a
           , 'b
           , 'c
           , 'd
           , 'e
           , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.true_t
           , 'f
           , 'h )
           with_block ]
       * [ `Staged_ledger of Staged_ledger.t ]
       * [ `Accounts_created of Account_id.t list ]
     , [> `Staged_ledger_application_failed of
          Staged_ledger.Staged_ledger_error.t
       | `Invalid_staged_ledger_diff of
         [ `Incorrect_target_staged_ledger_hash
         | `Incorrect_target_snarked_ledger_hash
         | `Incorrect_protocol_state of Error.t ]
         list ] )
     Deferred.Result.t

val validate_staged_ledger_hash :
     [ `Staged_ledger_already_materialized of Staged_ledger_hash.t ]
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.false_t
     , 'f
     , 'h )
     with_block
  -> ( ( 'a
       , 'b
       , 'c
       , 'd
       , 'e
       , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.true_t
       , 'f
       , 'h )
       with_block
     , [> `Staged_ledger_hash_mismatch ] )
     Result.t

val skip_staged_ledger_diff_validation :
     [ `This_block_has_a_trusted_staged_ledger ]
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.false_t
     , 'f
     , 'h )
     with_block
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.true_t
     , 'f
     , 'h )
     with_block

val reset_staged_ledger_diff_validation :
     'g
     * ( 'a
       , 'b
       , 'c
       , 'd
       , 'e
       , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.true_t
       , 'f
       , 'h )
       t
  -> 'g
     * ( 'a
       , 'b
       , 'c
       , 'd
       , 'e
       , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.false_t
       , 'f
       , 'h )
       t

val validate_protocol_versions :
     ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , [ `Protocol_versions ] * unit Mina_stdlib.Truth.false_t
     , 'h )
     with_header
  -> ( ( 'a
       , 'b
       , 'c
       , 'd
       , 'e
       , 'f
       , [ `Protocol_versions ] * unit Mina_stdlib.Truth.true_t
       , 'h )
       with_header
     , [> `Invalid_protocol_version | `Mismatched_protocol_version ] )
     Result.t

val skip_protocol_versions_validation :
     [ `This_block_has_valid_protocol_versions ]
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , [ `Protocol_versions ] * unit Mina_stdlib.Truth.false_t
     , 'h )
     with_block
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , 'f
     , [ `Protocol_versions ] * unit Mina_stdlib.Truth.true_t
     , 'h )
     with_block

val with_body :
     ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.false_t
     , 'f
     , [ `Block_contents ] * unit Mina_stdlib.Truth.false_t )
     with_header
  -> Staged_ledger_diff.Body.t
  -> ( 'a
     , 'b
     , 'c
     , 'd
     , 'e
     , [ `Staged_ledger_diff ] * unit Mina_stdlib.Truth.false_t
     , 'f
     , [ `Block_contents ] * unit Mina_stdlib.Truth.false_t )
     with_block
