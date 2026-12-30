(** This module is the core implementation of the in memory "full frontier".
 *  In this context, "full" refers to the fact that this frontier contains
 *  "fully expanded blockchain states" (i.e. [Breadcrumb]s). By comparison,
 *  the persistent frontier only contains "light blockchain states" (i.e.
 *  [Mina_block]s). This module is only concerned with the core
 *  data structure of the frontier, and is further wrapped with logic to
 *  integrate the core data structure with the various other concerns of
 *  the transition frontier (e.g. extensions, persistence, etc...) in the
 *  externally available [Transition_frontier] module.
 *)

open Mina_base
open Frontier_base
open Mina_state
module Root_ledger = Mina_ledger.Root

module type CONTEXT = sig
  val logger : Logger.t

  val precomputed_values : Precomputed_values.t

  val constraint_constants : Genesis_constants.Constraint_constants.t

  val consensus_constants : Consensus.Constants.t
end

include Frontier_intf.S

module Protocol_states_for_root_scan_state : sig
  type t = Protocol_state.value State_hash.With_state_hashes.t State_hash.Map.t

  val protocol_states_for_next_root_scan_state :
       t
    -> new_scan_state:Staged_ledger.Scan_state.t
    -> old_root_state:Protocol_state.value State_hash.With_state_hashes.t
    -> Protocol_state.value State_hash.With_state_hashes.t list
end

val create :
     context:(module CONTEXT)
  -> root_data:Root_data.t
  -> root_ledger:Mina_ledger.Ledger.Any_ledger.witness
  -> consensus_local_state:Consensus.Data.Local_state.t
  -> max_length:int
  -> persistent_root_instance:Persistent_root.Instance.t
  -> time_controller:Block_time.Controller.t
  -> t

val persistent_root_instance : t -> Persistent_root.Instance.t

val close : loc:string -> t -> unit

val root_data : t -> Root_data.t

val calculate_diffs : t -> Breadcrumb.t -> Diff.Full.E.t list

val protocol_states_for_root_scan_state :
  t -> Protocol_states_for_root_scan_state.t

val apply_diffs :
     t
  -> Diff.Full.E.t list
  -> enable_epoch_ledger_sync:[ `Enabled of Root_ledger.t | `Disabled ]
  -> has_long_catchup_job:bool
  -> [ `New_root_and_diffs_with_mutants of
       Root_identifier.t option * Diff.Full.With_mutant.t list ]

val size : t -> int

val common_ancestor :
     t
  -> Breadcrumb.t
  -> Breadcrumb.t
  -> ( State_hash.t
     , [ `Parent_not_found of State_hash.t * [ `Parent of State_hash.t ] ] )
     Result.t

module Util : sig
  (** given an heir, calculate the diff that will transition
      the root to that heir (assuming parent is the root) *)
  val calculate_root_transition_diff :
       protocol_states_for_root_scan_state:Protocol_states_for_root_scan_state.t
    -> parent:Breadcrumb.t
    -> successors:(Breadcrumb.t -> Breadcrumb.t list)
    -> Breadcrumb.t
    -> Diff.full Diff.Root_transition.t

  val to_protocol_states_map_exn :
       Protocol_state.value State_hash.With_state_hashes.t list
    -> Protocol_states_for_root_scan_state.t
end

module For_tests : sig
  val find_protocol_state_exn :
    t -> State_hash.t -> Mina_state.Protocol_state.value

  (** The merkle root of the root snarked ledger. *)
  val root_ledger_hash : t -> Mina_base.Ledger_hash.t

  (** The merkle roots of the masks between the root snarked ledger and the
      root's mask, lowest first. *)
  val ledger_hashes_below_root : t -> Mina_base.Ledger_hash.t list

  val gen_breadcrumb :
       verifier:Verifier.t
    -> ?send_to_random_pk:bool
    -> ?include_snark_work:bool
    -> ?map_blockchain_state:
         (   Mina_state.Blockchain_state.Value.t
          -> Mina_state.Blockchain_state.Value.t )
    -> unit
    -> (   Frontier_base.Breadcrumb.t
        -> Frontier_base.Breadcrumb.t Async_kernel.Deferred.t )
       Base_quickcheck.Generator.t

  val gen_breadcrumb_seq :
       ?include_snark_work:bool
    -> verifier:Verifier.t
    -> int
    -> (   Frontier_base.Breadcrumb.t
        -> Frontier_base.Breadcrumb.t list Async_kernel.Deferred.t )
       Base_quickcheck.Generator.t

  val temp_root_dir : string Lazy.t

  val create_frontier :
       epoch_ledger_backing_type:Mina_ledger.Root.Config.backing_type
    -> unit
    -> t Async_kernel.Deferred.t

  (** A frontier rebuilt at [t]'s root, as the daemon loads one: the root's
      staged ledger is built again from its scan state, over the root snarked
      ledger. *)
  val reload_frontier : t -> t Async_kernel.Deferred.t

  val clean_up_persistent_root : frontier:t -> unit

  val verifier : unit -> Verifier.t

  val max_length : int
end
