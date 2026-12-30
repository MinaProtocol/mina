(* masking_merkle_tree_intf.ml *)
(* the type of a Merkle tree mask associated with a parent Merkle tree *)
module type S = sig
  type t

  type unattached = t

  type parent

  type account

  type location

  type hash

  type key

  type token_id

  type token_id_set

  type account_id

  type account_id_set

  type hashed_account_id

  module Location : Merkle_ledger.Location_intf.S

  module Addr = Location.Addr

  (** create a mask with no parent *)
  val create : depth:int -> unit -> t

  val get_uuid : t -> Uuid.t

  type maps_t

  type accumulated_t

  module Attached : sig
    include
      Base_merkle_tree_intf.S
        with module Addr = Addr
        with module Location = Location
        with type account := account
         and type root_hash := hash
         and type hash := hash
         and type key := key
         and type token_id := token_id
         and type token_id_set := token_id_set
         and type account_id := account_id
         and type account_id_set := account_id_set
         and type hashed_account_id := hashed_account_id

    exception
      Dangling_parent_reference of
        Uuid.t * (* Location where null was set*) string

    (** get hash from mask, if present, else from its parent *)
    val get_hash : t -> Addr.t -> hash option

    (** commit all state to the parent, flush state locally *)
    val commit : t -> unit

    (** [commit_and_replace_parent ~loc t ~parent] commits [t] into its parent
        [parent], then makes [t] hold [parent]'s ledger and orphans [parent].
        Holders of [t] keep their ledger; every other holder of [parent],
        including the masks attached to it, fails on its next use. *)
    val commit_and_replace_parent : loc:string -> t -> parent:t -> unit

    (** [move ~loc t] returns a new handle on [t]'s ledger and orphans [t].
        Every other holder of [t], including the masks attached to it, fails
        on its next use. *)
    val move : loc:string -> t -> t

    (** [remove_parent t ~parent] attaches [t] to the parent of its parent
        [parent], which must hold no accounts and have the same merkle root.
        [parent] is left as an empty mask over its own parent, so anything
        still reading through it reads the same ledger. *)
    val remove_parent : t -> parent:t -> unit

    (** [unset_parent ~loc:__LOC__ t] detaches the parent from [t], after
        which [is_attached t] is [false]. The [loc] argument is shown in the
        [Dangling_parent_reference] exception, which will be raised if [t] is
        used while no parent is registered.
    *)
    val unset_parent : loc:string -> t -> unattached

    (** [discard ~loc t] orphans [t], as [unset_parent] does, without first
        checking that [t] and the masks below it are attached; it does nothing
        if [t] is already orphaned. *)
    val discard : loc:string -> t -> unit

    (** get mask parent *)
    val get_parent : t -> parent

    (* makes new mask instance with copied tables, re-use parent *)
    val copy : t -> t

    (* Adds specified accounts to the mask by laoding them from parent ledger.

       Could be useful for transaction processing when to pre-populate mask with the
       accounts used in processing a transaction (or a block) to ensure there are not loaded
       from parent on each lookup. I.e. these accounts will be cached in mask and accessing
       them during processing of a transaction won't use disk I/O.
    *)
    val unsafe_preload_accounts_from_parent : t -> account_id list -> unit

    val to_accumulated : t -> accumulated_t

    val append_maps : t -> maps_t -> unit

    val get_maps : t -> maps_t

    (** already have module For_testing from include above *)
    module For_testing : sig
      val location_in_mask : t -> location -> bool

      val address_in_mask : t -> Addr.t -> bool

      val current_location : t -> Location.t option
    end
  end

  (** tell mask about parent *)
  val set_parent :
    ?accumulated:accumulated_t -> unattached -> parent -> Attached.t
end
