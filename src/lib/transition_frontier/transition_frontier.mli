(** The transition frontier is the data structure for tracking active forks
 *  at the "frontier" of the blockchain being constructed by the network.
 *  It includes support for extensions (incremental views on top of this
 *  data structure), persistence (saving/loading the data structure
 *  to/from disk), and various queries.
 *)

open Async_kernel
open Mina_base
open Frontier_base
module Breadcrumb = Breadcrumb
module Diff = Diff
module Extensions = Extensions
module Persistent_root = Persistent_root
module Persistent_frontier = Persistent_frontier
module Root_data = Root_data
module Full_catchup_tree = Full_catchup_tree
module Root_ledger = Mina_ledger.Root

module type CONTEXT = sig
  val logger : Logger.t

  val precomputed_values : Precomputed_values.t

  val constraint_constants : Genesis_constants.Constraint_constants.t

  val consensus_constants : Consensus.Constants.t

  val proof_cache_db : Proof_cache_tag.cache_db

  val signature_kind : Mina_signature_kind.t
end

include Frontier_intf.S

type Structured_log_events.t += Added_breadcrumb_user_commands
  [@@deriving register_event]

type Structured_log_events.t += Applying_diffs of { diffs : Yojson.Safe.t list }
  [@@deriving register_event]

type Structured_log_events.t += Transition_frontier_loaded_from_persistence
  [@@deriving register_event]

type Structured_log_events.t += Persisted_frontier_loaded
  [@@deriving register_event]

type Structured_log_events.t += Persisted_frontier_fresh_boot
  [@@deriving register_event]

type Structured_log_events.t += Bootstrap_required [@@deriving register_event]

type Structured_log_events.t += Persisted_frontier_dropped
  [@@deriving register_event]

val max_catchup_chunk_length : int

(** Identifies one frontier among those a daemon creates, for work that must
    be applied only to the frontier it was done against. *)
module Generation : Core_kernel.Unique_id.Id

(** This frontier's generation, distinct from every other frontier's. *)
val generation : t -> Generation.t

(** The catchup tree attached to the frontier, if any. *)
val catchup_tree : t -> Full_catchup_tree.t option

(** Attach catchup's tree, replacing any attached before. Each breadcrumb the
    frontier adds from then on, and the root transition it applies with the
    add, update the tree in the same step. *)
val attach_catchup_tree : t -> Full_catchup_tree.t -> unit

(* This is the max length which is used when the transition frontier is initialized
 * via `load`. In other words, this will always be the max length of the transition
 * frontier as long as the `For_tests.load_with_max_length` is not used *)
val global_max_length : Genesis_constants.t -> int

val load :
     ?retry_with_fresh_db:bool
  -> ?max_frontier_depth:int
  -> ?set_best_tip:bool
  -> context:(module CONTEXT)
  -> verifier:Verifier.t
  -> consensus_local_state:Consensus.Data.Local_state.t
  -> persistent_root:Persistent_root.t
  -> persistent_frontier:Persistent_frontier.t
  -> unit
  -> ( t
     , [ `Failure of string
       | `Bootstrap_required
       | `Persistent_frontier_malformed
       | `Snarked_ledger_mismatch ] )
     Deferred.Result.t

(** Close the frontier. Closing a frontier that is already closing, or closed,
    does nothing more, and is determined when the first close is. *)
val close : loc:string -> t -> unit Deferred.t

val closed : t -> unit Deferred.t

(** Add a breadcrumb, and make any root transition that is then due. Raises
    if the frontier has started closing, before changing anything: closing
    detaches the breadcrumbs' masks, and a root transition on a closing
    frontier could rotate the epoch ledgers that the next frontier uses. *)
val add_breadcrumb_exn : t -> Breadcrumb.t -> unit Deferred.t

(** A root transition applied while adding a breadcrumb. The previous root
    leaves the frontier for its root history, and [garbage] holds the blocks on
    the branches the move discarded. *)
type root_transition =
  { previous_root : State_hash.t
  ; new_root : State_hash.t
  ; garbage : State_hash.t list
  }

(** [add_breadcrumb_exn], also returning the root transition the add made due
    and applied with it, if any. *)
val add_breadcrumb_reporting_root_exn :
  t -> Breadcrumb.t -> root_transition option Deferred.t

val persistent_root : t -> Persistent_root.t

val persistent_frontier : t -> Persistent_frontier.t

val root_snarked_ledger : t -> Root_ledger.t

val extensions : t -> Extensions.t

val genesis_state_hash : t -> State_hash.t

val rejected_blocks :
  ( State_hash.t
  * Network_peer.Envelope.Sender.t
  * Block_time.t
  * [ `Invalid_proof
    | `Invalid_delta_transition_chain_proof
    | `Invalid_body_reference
    | `Too_early
    | `Too_late
    | `Invalid_genesis_protocol_state
    | `Invalid_protocol_version
    | `Mismatched_protocol_version ] )
  Core.Queue.t

val validated_blocks :
  (State_hash.t * Network_peer.Envelope.Sender.t * Block_time.t) Core.Queue.t

(** Build the proving spec for a job that is pending in the best tip. *)
val single_spec_of_job :
     t
  -> Staged_ledger.Available_job.t
  -> ( Transaction_witness.t
     , Ledger_proof.Cached.t )
     Snark_work_lib.Work.Single.Spec.t
     Core_kernel.Or_error.t
     Deferred.t

module For_tests : sig
  open Core_kernel
  open Signature_lib

  val gen_genesis_breadcrumb :
       ?logger:Logger.t
    -> verifier:Verifier.t
    -> precomputed_values:Precomputed_values.t
    -> unit
    -> Breadcrumb.t Quickcheck.Generator.t

  val temp_root_dir : string Lazy.t

  val gen_persistence :
       ?logger:Logger.t
    -> verifier:Verifier.t
    -> precomputed_values:Precomputed_values.t
    -> unit
    -> (Persistent_root.t * Persistent_frontier.t) Quickcheck.Generator.t

  val gen :
       ?logger:Logger.t
    -> verifier:Verifier.t
    -> ?trust_system:Trust_system.t
    -> ?consensus_local_state:Consensus.Data.Local_state.t
    -> precomputed_values:Precomputed_values.t
    -> ?create_root_and_accounts:
         (   config:Mina_ledger.Root.Config.t
          -> depth:int
          -> unit
          -> Root_ledger.t Async.Deferred.Or_error.t )
         * (Private_key.t option * Account.t) list
    -> ?gen_root_breadcrumb:
         ( Breadcrumb.t
         * Mina_state.Protocol_state.value
           Mina_base.State_hash.With_state_hashes.t
           list )
         Quickcheck.Generator.t
    -> max_length:int
    -> size:int
    -> unit
    -> t Quickcheck.Generator.t

  val gen_with_branch :
       ?logger:Logger.t
    -> verifier:Verifier.t
    -> ?trust_system:Trust_system.t
    -> ?consensus_local_state:Consensus.Data.Local_state.t
    -> precomputed_values:Precomputed_values.t
    -> ?create_root_and_accounts:
         (   config:Mina_ledger.Root.Config.t
          -> depth:int
          -> unit
          -> Root_ledger.t Async.Deferred.Or_error.t )
         * (Private_key.t option * Account.t) list
    -> ?gen_root_breadcrumb:
         ( Breadcrumb.t
         * Mina_state.Protocol_state.value
           Mina_base.State_hash.With_state_hashes.t
           list )
         Quickcheck.Generator.t
    -> ?get_branch_root:(t -> Breadcrumb.t)
    -> max_length:int
    -> frontier_size:int
    -> branch_size:int
    -> unit
    -> (t * Breadcrumb.t list) Quickcheck.Generator.t
end
