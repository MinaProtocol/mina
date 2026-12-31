open Core
open Signature_lib
open Merkle_ledger
open Mina_base

module Ledger_inner = struct
  module Location_at_depth : Merkle_ledger.Location_intf.S =
    Merkle_ledger.Location

  module Location_binable = struct
    module Arg = struct
      type t = Location_at_depth.t =
        | Generic of Mina_stdlib.Bigstring.Stable.Latest.t
        | Account of Location_at_depth.Addr.Stable.Latest.t
        | Hash of Location_at_depth.Addr.Stable.Latest.t
      [@@deriving bin_io_unversioned, hash, sexp, compare]
    end

    type t = Arg.t =
      | Generic of Mina_stdlib.Bigstring.t
      | Account of Location_at_depth.Addr.t
      | Hash of Location_at_depth.Addr.t
    [@@deriving hash, sexp, compare]

    include Comparable.Make_binable (Arg)
    include Hashable.Make_binable (Arg) [@@deriving sexp, compare, hash, yojson]
  end

  module Kvdb : Intf.Key_value_database with type config := string =
    Rocksdb.Database

  module Hash = struct
    module Arg = struct
      type t = Ledger_hash.Stable.Latest.t
      [@@deriving sexp, compare, hash, bin_io_unversioned]
    end

    module type Intf = sig
      type t [@@deriving sexp, of_sexp, hash, equal, compare, yojson]

      type account

      include Binable.S with type t := t

      include module type of Hashable.Make_binable (Arg)

      val to_base58_check : t -> string

      val merge : height:int -> t -> t -> t

      val hash_account : account -> t

      val empty_account : t
    end

    [%%versioned
    module Stable = struct
      module V1 = struct
        type t = Ledger_hash.Stable.V1.t
        [@@deriving sexp, compare, hash, equal, yojson]

        let (_ : (t, Arg.t) Type_equal.t) = Type_equal.T

        let to_latest = Fn.id

        include Hashable.Make_binable (Arg)

        let to_base58_check = Ledger_hash.to_base58_check

        let merge = Ledger_hash.merge

        let hash_account = Fn.compose Ledger_hash.of_digest Account.digest

        let empty_account =
          Ledger_hash.of_digest (Lazy.force Account.empty_digest)
      end
    end]

    module Hardfork = struct
      type t = Ledger_hash.Stable.V1.t
      [@@deriving sexp, compare, hash, equal, yojson, bin_io_unversioned]

      include Hashable.Make_binable (Arg)

      let to_base58_check = Ledger_hash.to_base58_check

      let merge = Ledger_hash.merge

      let hash_account =
        Fn.compose Ledger_hash.of_digest Mina_base.Account.Hardfork.digest

      let empty_account =
        Ledger_hash.of_digest (Lazy.force Account.Hardfork.empty_digest)
    end
  end

  module Account = struct
    module type Intf = sig
      type t [@@deriving sexp, of_sexp, equal, compare]

      include Binable.S with type t := t

      val balance : t -> Currency.Balance.t

      val empty : t

      val identifier : t -> Account_id.t

      val hashed_identifier : t -> Hashed_account_id.t

      val token : t -> Token_id.t
    end

    [%%versioned
    module Stable = struct
      module V3 = struct
        type t = Account.Stable.V4.t [@@deriving equal, compare, sexp]

        let to_latest = Fn.id

        let identifier = Account.identifier

        let hashed_identifier = Account.hashed_identifier

        let balance Account.{ balance; _ } = balance

        let empty = Account.empty

        let token = Account.token_id
      end
    end]

    let empty = Stable.Latest.empty

    let initialize = Account.initialize

    module Hardfork = struct
      include Mina_base.Account.Hardfork

      let token = token_id
    end
  end

  module Make_inputs
      (Account : Account.Intf)
      (Hash : Hash.Intf with type account := Account.t) =
  struct
    module Key = Public_key.Compressed
    module Token_id = Token_id
    module Account_id = Account_id
    module Hashed_account_id = Hashed_account_id

    module Balance = struct
      include Currency.Balance

      let to_int = to_nanomina_int
    end

    module Account = Account
    module Hash = Hash
    module Kvdb = Kvdb
    module Location = Location_at_depth
    module Location_binable = Location_binable

    module Lookup_keys = Merkle_ledger.Lookup_keys.Public_key_hash (struct
      module Key = Key
      module Token_id = Token_id
      module Account_id = Account_id
      module Hashed_account_id = Hashed_account_id
    end)
  end

  module type Account_Db =
    Merkle_ledger.Intf.Ledger.DATABASE
      with module Location = Location_at_depth
      with module Addr = Location_at_depth.Addr
      with type root_hash := Ledger_hash.t
       and type hash := Ledger_hash.t
       and type key := Public_key.Compressed.t
       and type token_id := Token_id.t
       and type token_id_set := Token_id.Set.t
       and type account_id_set := Account_id.Set.t
       and type hashed_account_id := Hashed_account_id.t
       and type account_id := Account_id.t

  module Mask_maps = Mask_maps.F (Location_at_depth)

  module Inputs = struct
    include Make_inputs (Account.Stable.Latest) (Hash.Stable.Latest)
    module Mask_maps = Mask_maps
  end

  module Hardfork_inputs = Make_inputs (Account.Hardfork) (Hash.Hardfork)

  module Db : Account_Db with type account := Account.t = Database.Make (Inputs)

  module Hardfork_db : Account_Db with type account := Account.Hardfork.t =
    Database.Make (Hardfork_inputs)

  module Null = Null_ledger.Make (Inputs)

  module Any_ledger :
    Merkle_ledger.Intf.Ledger.ANY
      with module Location = Location_at_depth
      with type account := Account.t
       and type key := Public_key.Compressed.t
       and type token_id := Token_id.t
       and type token_id_set := Token_id.Set.t
       and type account_id := Account_id.t
       and type account_id_set := Account_id.Set.t
       and type hashed_account_id := Hashed_account_id.t
       and type hash := Hash.t =
    Merkle_ledger.Any_ledger.Make_base (Inputs)

  module Mask :
    Merkle_mask.Masking_merkle_tree_intf.S
      with module Location = Location_at_depth
       and module Attached.Addr = Location_at_depth.Addr
      with type account := Account.t
       and type key := Public_key.Compressed.t
       and type token_id := Token_id.t
       and type token_id_set := Token_id.Set.t
       and type account_id := Account_id.t
       and type account_id_set := Account_id.Set.t
       and type hashed_account_id := Hashed_account_id.t
       and type hash := Hash.t
       and type location := Location_at_depth.t
       and type parent := Any_ledger.M.t
       and type maps_t := Mask_maps.t =
  Merkle_mask.Masking_merkle_tree.Make (struct
    include Inputs
    module Base = Any_ledger.M
  end)

  (** [Hash] with the hashing taken out: both [merge] and [hash_account] are
      constant. The hash type is unchanged, so a structure built over this
      still attaches to one built over the real [Hash]; what changes is that
      it computes nothing, and so the values it reports are meaningless. *)
  module Do_not_hash = struct
    include Hash.Stable.Latest

    let merge ~height:_ _ _ = empty_account

    let hash_account _ = empty_account
  end

  (** A mask that does no hashing, for ledgers that are written to and then
      discarded without their merkle hashes ever being read. Every operation
      is the one {!Mask} has; the difference is entirely in the [Hash] it is
      built over. It is statically a different type from {!Mask}, so the two
      cannot be confused. *)
  module Non_hashing_mask :
    Merkle_mask.Masking_merkle_tree_intf.S
      with module Location = Location_at_depth
       and module Attached.Addr = Location_at_depth.Addr
      with type account := Account.t
       and type key := Public_key.Compressed.t
       and type token_id := Token_id.t
       and type token_id_set := Token_id.Set.t
       and type account_id := Account_id.t
       and type account_id_set := Account_id.Set.t
       and type hashed_account_id := Hashed_account_id.t
       and type hash := Hash.t
       and type location := Location_at_depth.t
       and type parent := Any_ledger.M.t
       and type maps_t := Mask_maps.t =
  Merkle_mask.Masking_merkle_tree.Make (struct
    include Inputs
    module Base = Any_ledger.M
    module Hash = Do_not_hash
  end)

  module Maskable :
    Merkle_mask.Maskable_merkle_tree_intf.S
      with module Location = Location_at_depth
      with module Addr = Location_at_depth.Addr
      with type account := Account.t
       and type key := Public_key.Compressed.t
       and type token_id := Token_id.t
       and type token_id_set := Token_id.Set.t
       and type account_id := Account_id.t
       and type account_id_set := Account_id.Set.t
       and type hashed_account_id := Hashed_account_id.t
       and type hash := Hash.t
       and type root_hash := Hash.t
       and type unattached_mask := Mask.t
       and type attached_mask := Mask.Attached.t
       and type accumulated_t := Mask.accumulated_t
       and type maps_t := Mask_maps.t
       and type t := Any_ledger.M.t =
  Merkle_mask.Maskable_merkle_tree.Make (struct
    include Inputs
    module Base = Any_ledger.M
    module Mask = Mask

    let mask_to_base m = Any_ledger.cast (module Mask.Attached) m
  end)

  (** {!Maskable} for {!Non_hashing_mask}. Masks of the two kinds are
      registered separately, as they must be: they are different types. *)
  module Non_hashing_maskable = Merkle_mask.Maskable_merkle_tree.Make (struct
    include Inputs
    module Base = Any_ledger.M
    module Hash = Do_not_hash
    module Mask = Non_hashing_mask

    let mask_to_base m = Any_ledger.cast (module Non_hashing_mask.Attached) m
  end)

  include Mask.Attached
  module Debug = Maskable.Debug

  type maskable_ledger = t

  module Make_converting (Converting_inputs : sig
    val convert : Account.t -> Account.Hardfork.t
  end) :
    Merkle_ledger.Intf.Ledger.Converting.WITH_DATABASE
      with module Location = Location
       and module Addr = Location.Addr
      with type root_hash := Ledger_hash.t
       and type hash := Ledger_hash.t
       and type account := Account.t
       and type key := Signature_lib.Public_key.Compressed.t
       and type token_id := Token_id.t
       and type token_id_set := Token_id.Set.t
       and type account_id := Account_id.t
       and type account_id_set := Account_id.Set.t
       and type hashed_account_id := Hashed_account_id.t
       and type converted_account := Account.Hardfork.t
       and type primary_ledger = Db.t
       and type converting_ledger = Hardfork_db.t =
    Converting_merkle_tree.With_database
      (struct
        type converted_account = Account.Hardfork.t

        let convert = Converting_inputs.convert

        let converted_equal = Account.Hardfork.equal

        include Inputs
      end)
      (Db)
      (Hardfork_db)

  let of_any_ledger ledger =
    let mask = Mask.create ~depth:(Any_ledger.M.depth ledger) () in
    Maskable.register_mask ledger mask

  let of_database db =
    let casted = Any_ledger.cast (module Db) db in
    let mask = Mask.create ~depth:(Db.depth db) () in
    Maskable.register_mask casted mask

  (* Mask.Attached.create () fails, can't create an attached mask directly
     shadow create in order to create an attached mask
  *)
  let create ?directory_name ~depth () =
    of_database (Db.create ?directory_name ~depth ())

  let create_ephemeral_with_base ~depth () =
    let maskable = Null.create ~depth () in
    let casted = Any_ledger.cast (module Null) maskable in
    let mask = Mask.create ~depth () in
    (casted, Maskable.register_mask casted mask)

  let create_ephemeral ~depth () =
    let _base, mask = create_ephemeral_with_base ~depth () in
    mask

  (** Create a new empty ledger.

      Warning: This skips mask registration, for use in transaction logic,
      where we always have either 0 or 1 masks, and the mask is always either
      committed or discarded. This function is deliberately not exposed in the
      public API of this module.

      This should *NOT* be used to create a ledger for other purposes.
  *)
  let empty ~depth () =
    let mask = Mask.create ~depth () in
    (* We don't register the mask here. This is only used in transaction logic,
       where we don't want to unregister. Transaction logic is also
       synchronous, so we don't need to worry that our mask will be reparented.
    *)
    Mask.set_parent mask (Any_ledger.cast (module Null) (Null.create ~depth ()))

  (** Create a ledger as a mask on top of the existing ledger.

      Warning: This skips mask registration, for use in transaction logic,
      where we always have either 0 or 1 masks, and the mask is always either
      committed or discarded. This function is deliberately not exposed in the
      public API of this module.

      This should *NOT* be used to create a ledger for other purposes.
  *)
  let create_masked (t : t) : t =
    let mask = Mask.create ~depth:(depth t) () in
    (* We don't register the mask here. This is only used in transaction logic,
       where we don't want to unregister. Transaction logic is also
       synchronous, so we don't need to worry that our mask will be reparented.
    *)
    Mask.set_parent mask (Any_ledger.cast (module Mask.Attached) t)

  (** Apply a mask to a ledger.

      Warning: The first argument is ignored, instead calling [commit]
      directly. This is used to support the different ledger kinds in
      transaction logic, where some of the 'masks' returned by [create_masked]
      do not hold a reference to their parent. This function is deliberately
      not exposed in the public API of this module.

      This should *NOT* be used to apply a mask for other purposes.
  *)
  let apply_mask (_t : t) ~(masked : t) = commit masked

  let with_ledger ~depth ~f =
    let ledger = create ~depth () in
    try
      let result = f ledger in
      close ledger ; result
    with exn -> close ledger ; raise exn

  let with_ephemeral_ledger ~depth ~f =
    let _base_ledger, masked_ledger = create_ephemeral_with_base ~depth () in
    try
      let result = f masked_ledger in
      let (_ : Mask.t) =
        Maskable.unregister_mask_exn ~loc:__LOC__ masked_ledger
      in
      result
    with exn ->
      let (_ : Mask.t) =
        Maskable.unregister_mask_exn ~loc:__LOC__ masked_ledger
      in
      raise exn

  let packed t = Any_ledger.cast (module Mask.Attached) t

  let register_mask t mask =
    let accumulated = Mask.Attached.to_accumulated t in
    Maskable.register_mask ~accumulated (packed t) mask

  let append_maps = Maskable.append_maps

  let get_maps = Maskable.get_maps

  let unsafe_preload_accounts_from_parent =
    Maskable.unsafe_preload_accounts_from_parent

  let unregister_mask_exn ~loc mask = Maskable.unregister_mask_exn ~loc mask

  type unattached_mask = Mask.t

  type attached_mask = Mask.Attached.t

  type accumulated_t = Mask.accumulated_t

  (* inside MaskedLedger, the functor argument has assigned to location, account, and path
     but the module signature for the functor result wants them, so we declare them here *)
  type location = Location.t

  (* TODO: Don't allocate: see Issue #1191 *)
  let fold_until t ~init ~f ~finish =
    let%map.Async.Deferred accounts = to_list t in
    List.fold_until accounts ~init ~f ~finish

  let create_new_account_exn t account_id account =
    let action, _ =
      get_or_create_account t account_id account |> Or_error.ok_exn
    in
    if [%equal: [ `Existed | `Added ]] action `Existed then
      failwith
        (sprintf
           !"Could not create a new account with pk \
             %{sexp:Public_key.Compressed.t}: Account already exists"
           (Account_id.public_key account_id) )

  let create_new_account t account_id account =
    Or_error.try_with (fun () -> create_new_account_exn t account_id account)

  (* shadows definition in MaskedLedger, extra assurance hash is of right type  *)
  let merkle_root t =
    Ledger_hash.of_hash (merkle_root t :> Random_oracle.Digest.t)

  let get_or_create ledger account_id =
    let open Or_error.Let_syntax in
    let%bind action, loc =
      get_or_create_account ledger account_id (Account.initialize account_id)
    in
    let%map account =
      Result.of_option (get ledger loc)
        ~error:
          (Error.of_string
             "get_or_create: Account was not found in the ledger after creation" )
    in
    (action, account, loc)

  let create_empty_exn ledger account_id =
    let start_hash = merkle_root ledger in
    match
      get_or_create_account ledger account_id Account.empty |> Or_error.ok_exn
    with
    | `Existed, _ ->
        failwith "create_empty for a key already present"
    | `Added, new_loc ->
        assert (Ledger_hash.equal start_hash (merkle_root ledger)) ;
        (merkle_path ledger new_loc, Account.empty)

  module Converting_for_tests = struct
    module Converting_ledger :
      Merkle_ledger.Intf.Ledger.Converting.WITH_DATABASE
        with module Location = Location
         and module Addr = Location.Addr
        with type root_hash := Ledger_hash.t
         and type hash := Ledger_hash.t
         and type account := Account.t
         and type key := Signature_lib.Public_key.Compressed.t
         and type token_id := Token_id.t
         and type token_id_set := Token_id.Set.t
         and type account_id := Account_id.t
         and type account_id_set := Account_id.Set.t
         and type hashed_account_id := Hashed_account_id.t
         and type converted_account := Account.Hardfork.t
         and type primary_ledger = Db.t
         and type converting_ledger = Hardfork_db.t =
      Converting_merkle_tree.With_database
        (struct
          type converted_account = Account.Hardfork.t

          let convert =
            Account.Hardfork.migrate_to_mesa
              ~hardfork_slot:Mina_numbers.Global_slot_since_genesis.zero

          let converted_equal = Account.Hardfork.equal

          include Inputs
        end)
        (Db)
        (Hardfork_db)

    let create_converting_with_base ~config ~logger ~depth () =
      let converting_ledger =
        Converting_ledger.create ~config ~logger ~depth ()
      in
      let casted =
        Any_ledger.cast (module Converting_ledger) converting_ledger
      in
      let mask = Mask.create ~depth () in
      ( Maskable.register_mask casted mask
      , Converting_ledger.converting_ledger converting_ledger )

    let with_converting_ledger ~logger ~depth ~f =
      let ledger_and_base =
        create_converting_with_base ~config:Converting_ledger.Config.Temporary
          ~logger ~depth ()
      in
      try
        let result = f ledger_and_base in
        close (fst ledger_and_base) ;
        Ok result
      with exn ->
        close (fst ledger_and_base) ;
        Error (Error.of_exn exn)

    let with_converting_ledger_exn ~logger ~depth ~f =
      with_converting_ledger ~logger ~depth ~f |> Or_error.ok_exn
  end
end

include Ledger_inner
include Mina_transaction_logic.Make (Ledger_inner)

let apply_transaction_second_pass ledger (t : Transaction_partially_applied.t) =
  let t : Transaction_partially_applied.t =
    match t with
    | Zkapp_command c ->
        Zkapp_command
          { c with
            global_state = { c.global_state with first_pass_ledger = ledger }
          }
    | Signed_command _ | Fee_transfer _ | Coinbase _ ->
        t
  in
  apply_transaction_second_pass ledger t

(** A ledger that does not maintain its merkle hashes.

    A block producer picks the transactions for a block by applying candidates
    to a throwaway ledger and keeping nothing but the accept/reject answer.
    Maintaining hashes for such a ledger is wasted work: an account hash, a
    fetch of the merkle path being updated and a merge per level, for every
    account a candidate touches and every account it creates. This is
    transaction logic instantiated over a mask that computes none of it.

    Every operation below is the corresponding one on that mask, unchanged --
    nothing here has to avoid hashing, because there is no hashing underneath
    to avoid. What the ledger reports as its root, and every merkle path
    through it, is therefore meaningless; the type is abstract outside this
    module so that those values cannot reach anything that would believe
    them. *)
module Non_hashing_ledger = struct
  module Attached = Non_hashing_mask.Attached

  module L :
    Ledger_intf.S
      with type t = Non_hashing_mask.Attached.t
       and type location = Location.t = struct
    type t = Attached.t

    type location = Location.t

    let get = Attached.get

    let location_of_account = Attached.location_of_account

    let set = Attached.set

    let get_or_create_account = Attached.get_or_create_account

    (* Neither this ledger's root nor its parent's: the mask underneath
       reports whatever a merge of nothing gives. Transaction logic reads it
       only to stamp it into a [previous_hash] field, and nothing on this path
       reads that field back, so no caller can be misled by it. *)
    let merkle_root t =
      Ledger_hash.of_hash (Attached.merkle_root t :> Random_oracle.Digest.t)

    (* [Ledger_inner] builds the definitions below on top of the mask it uses;
       they are repeated here over this one, unchanged. *)
    let create_new_account t account_id account =
      Or_error.try_with (fun () ->
          let action, _ =
            get_or_create_account t account_id account |> Or_error.ok_exn
          in
          if [%equal: [ `Existed | `Added ]] action `Existed then
            failwith
              (sprintf
                 !"Could not create a new account with pk \
                   %{sexp:Public_key.Compressed.t}: Account already exists"
                 (Account_id.public_key account_id) ) )

    let get_or_create t account_id =
      let open Or_error.Let_syntax in
      let%bind action, loc =
        get_or_create_account t account_id (Account.initialize account_id)
      in
      let%map account =
        Result.of_option (get t loc)
          ~error:
            (Error.of_string
               "get_or_create: Account was not found in the ledger after \
                creation" )
      in
      (action, account, loc)

    let empty ~depth () =
      Non_hashing_mask.set_parent
        (Non_hashing_mask.create ~depth ())
        (Any_ledger.cast (module Null) (Null.create ~depth ()))

    let with_ledger ~depth ~f = f (empty ~depth ())

    let create_masked (t : t) : t =
      Non_hashing_mask.set_parent
        (Non_hashing_mask.create ~depth:(Attached.depth t) ())
        (Any_ledger.cast (module Attached) t)

    let apply_mask (_t : t) ~(masked : t) = Attached.commit masked
  end

  include L
  include Mina_transaction_logic.Make (L)

  type unattached_mask = Non_hashing_mask.t

  (** Open a non-hashing ledger over [ledger]. Writes are held in a mask of
      its own and are never committed, so [ledger] is left untouched. *)
  let of_ledger (ledger : Ledger_inner.t) : t =
    Non_hashing_mask.set_parent
      (Non_hashing_mask.create ~depth:(Ledger_inner.depth ledger) ())
      (Any_ledger.cast (module Mask.Attached) ledger)

  let create_mask (t : t) = Non_hashing_mask.create ~depth:(Attached.depth t) ()

  let register_mask (t : t) (mask : unattached_mask) : t =
    let accumulated = Attached.to_accumulated t in
    Non_hashing_maskable.register_mask ~accumulated
      (Any_ledger.cast (module Attached) t)
      mask

  let commit = Attached.commit

  let unregister_mask_exn ~loc (mask : t) : unattached_mask =
    Non_hashing_maskable.unregister_mask_exn ~loc mask

  let within_mask l ~f =
    let mask = register_mask l (create_mask l) in
    let r = f mask in
    if Result.is_ok r then commit mask ;
    ignore (unregister_mask_exn ~loc:Caml.__LOC__ mask : unattached_mask) ;
    r
end

(* use mask to restore ledger after application *)
let merkle_root_after_zkapp_command_exn ~constraint_constants ~global_slot
    ~txn_state_view ledger zkapp_command =
  let signature_kind = Mina_signature_kind.t_DEPRECATED in
  let mask = Mask.create ~depth:(depth ledger) () in
  let masked_ledger = register_mask ledger mask in
  let _applied =
    Or_error.ok_exn
      (apply_zkapp_command_unchecked ~signature_kind ~constraint_constants
         ~global_slot ~state_view:txn_state_view masked_ledger
         (Zkapp_command.Valid.forget zkapp_command) )
  in
  let root = merkle_root masked_ledger in
  ignore (unregister_mask_exn ~loc:__LOC__ masked_ledger : unattached_mask) ;
  root

(* use mask to restore ledger after application *)
let merkle_root_after_user_command_exn ~constraint_constants ~txn_global_slot
    ledger cmd =
  let mask = Mask.create ~depth:(depth ledger) () in
  let masked_ledger = register_mask ledger mask in
  let _applied =
    Or_error.ok_exn
      (apply_user_command ~constraint_constants ~txn_global_slot masked_ledger
         cmd )
  in
  let root = merkle_root masked_ledger in
  ignore (unregister_mask_exn ~loc:__LOC__ masked_ledger : unattached_mask) ;
  root

type init_state =
  ( Signature_lib.Keypair.t
  * Currency.Amount.t
  * Mina_numbers.Account_nonce.t
  * Account_timing.t )
  array
[@@deriving sexp_of]

let gen_initial_ledger_state : init_state Quickcheck.Generator.t =
  let open Quickcheck.Generator.Let_syntax in
  let%bind n_accounts = Int.gen_incl 2 10 in
  let%bind keypairs = Quickcheck_lib.replicate_gen Keypair.gen n_accounts in
  let%bind balances =
    let gen_balance =
      let%map whole_balance = Int.gen_incl 500_000_000 1_000_000_000 in
      Currency.Amount.of_mina_int_exn whole_balance
    in
    Quickcheck_lib.replicate_gen gen_balance n_accounts
  in
  let%bind nonces =
    Quickcheck_lib.replicate_gen
      ( Quickcheck.Generator.map ~f:Mina_numbers.Account_nonce.of_int
      @@ Int.gen_incl 0 1000 )
      n_accounts
  in
  let rec zip3_exn a b c =
    match (a, b, c) with
    | [], [], [] ->
        []
    | x :: xs, y :: ys, z :: zs ->
        (x, y, z, Account_timing.Untimed) :: zip3_exn xs ys zs
    | _ ->
        failwith "zip3 unequal lengths"
  in
  return @@ Array.of_list @@ zip3_exn keypairs balances nonces

let apply_initial_ledger_state : t -> init_state -> unit =
 fun t accounts ->
  Array.iter accounts ~f:(fun (kp, balance, nonce, timing) ->
      let pk_compressed = Public_key.compress kp.public_key in
      let account_id = Account_id.create pk_compressed Token_id.default in
      let account = Account.initialize account_id in
      let account' =
        { account with
          balance =
            Currency.Balance.of_nanomina_int_exn
              (Currency.Amount.to_nanomina_int balance)
        ; nonce
        ; timing
        }
      in
      create_new_account_exn t account_id account' )

let%test_unit "tokens test" =
  let open Mina_transaction_logic.For_tests in
  let open Zkapp_command_builder in
  let signature_kind = Mina_signature_kind.Testnet in
  let constraint_constants =
    Genesis_constants.For_unit_tests.Constraint_constants.t
  in
  let keypair_and_amounts = Quickcheck.random_value (Init_ledger.gen ()) in
  let ledger_get_exn ledger pk token =
    match
      Ledger_inner.get_or_create ledger (Account_id.create pk token)
      |> Or_error.ok_exn
    with
    | `Added, _, _ ->
        failwith "Account did not exist"
    | `Existed, acct, _ ->
        acct
  in
  let pk =
    let kp, _ = keypair_and_amounts.(0) in
    Public_key.compress kp.public_key
  in
  let main (ledger : t) =
    let execute_zkapp_command_transaction
        (account_updates :
          (Account_update.Body.Simple.t, unit, unit) Zkapp_command.Call_forest.t
          ) : unit =
      let _, ({ nonce; _ } : Account.t), _ =
        Ledger_inner.get_or_create ledger
          (Account_id.create pk Token_id.default)
        |> Or_error.ok_exn
      in
      let zkapp_command =
        mk_zkapp_command ~fee:7 ~fee_payer_pk:pk ~fee_payer_nonce:nonce
          account_updates
      in
      match
        apply_zkapp_command_unchecked ~signature_kind ~constraint_constants
          ~global_slot:
            (Mina_numbers.Global_slot_since_genesis.succ
               view.global_slot_since_genesis )
          ~state_view:view ledger zkapp_command
      with
      | Ok ({ command = { status; _ }; _ }, _) -> (
          match status with
          | Transaction_status.Applied ->
              ()
          | Failed failures ->
              let indexed_failures :
                  (int * Transaction_status.Failure.t list) list =
                Transaction_status.Failure.Collection.to_display failures
              in
              let formatted_failures =
                List.map indexed_failures ~f:(fun (ndx, fails) ->
                    sprintf "Index: %d  Failures: %s" ndx
                      ( List.map fails ~f:Transaction_status.Failure.to_string
                      |> String.concat ~sep:"," ) )
                |> String.concat ~sep:"; "
              in
              failwithf "Transaction failed: %s" formatted_failures () )
      | Error err ->
          failwithf "Error executing transaction: %s" (Error.to_string_hum err)
            ()
    in
    let token_funder, _ = keypair_and_amounts.(1) in
    let token_funder_pk = token_funder.public_key |> Public_key.compress in
    let token_owner = Keypair.create () in
    let token_owner_pk = token_owner.public_key |> Public_key.compress in
    let token_account1 = Keypair.create () in
    let token_account2 = Keypair.create () in
    (* patch ledger so that token funder account has Proof send permission and a
       zkapp acount dummy verification key

       allows use of Proof authorization in `create_token` zkApp, below
    *)
    iteri ledger ~f:(fun _n acct ->
        if
          Public_key.Compressed.equal
            (Mina_base.Account.public_key acct)
            token_funder_pk
        then
          let acct_id = Account_id.create token_funder_pk Token_id.default in
          let loc = Option.value_exn @@ location_of_account ledger acct_id in
          let acct_with_zkapp =
            { acct with
              permissions =
                { acct.permissions with send = Permissions.Auth_required.Proof }
            ; zkapp =
                Some
                  { Zkapp_account.default with
                    verification_key =
                      Some
                        (Zkapp_account.with_current_version
                           With_hash.
                             { data = Side_loaded_verification_key.dummy
                             ; hash = Zkapp_account.dummy_vk_hash ()
                             } )
                  }
            }
          in
          set ledger loc acct_with_zkapp ) ;
    let account_creation_fee =
      Currency.Fee.to_nanomina_int constraint_constants.account_creation_fee
    in
    let create_token :
        (Account_update.Body.Simple.t, unit, unit) Zkapp_command.Call_forest.t =
      mk_forest
        [ mk_node
            (mk_account_update_body
               (Proof (Zkapp_account.dummy_vk_hash ()))
               No token_funder Token_id.default
               (-(4 * account_creation_fee)) )
            []
        ; mk_node
            (mk_account_update_body Signature No token_owner Token_id.default
               (3 * account_creation_fee) )
            []
        ]
    in
    let custom_token_id =
      Account_id.derive_token_id
        ~owner:(Account_id.create token_owner_pk Token_id.default)
    in
    let token_minting =
      mk_forest
        [ mk_node
            (mk_account_update_body Signature No token_owner Token_id.default
               (-account_creation_fee) )
            [ mk_node
                (mk_account_update_body None_given Parents_own_token
                   token_account1 custom_token_id 100 )
                []
            ]
        ]
    in
    let token_transfers =
      mk_forest
        [ mk_node
            (mk_account_update_body Signature No token_owner Token_id.default
               (-account_creation_fee) )
            [ mk_node
                (mk_account_update_body Signature Parents_own_token
                   token_account1 custom_token_id (-30) )
                []
            ; mk_node
                (mk_account_update_body None_given Parents_own_token
                   token_account2 custom_token_id 30 )
                []
            ; mk_node
                (mk_account_update_body Signature Parents_own_token
                   token_account1 custom_token_id (-10) )
                []
            ; mk_node
                (mk_account_update_body None_given Parents_own_token
                   token_account2 custom_token_id 10 )
                []
            ; mk_node
                (mk_account_update_body Signature Parents_own_token
                   token_account2 custom_token_id (-5) )
                []
            ; mk_node
                (mk_account_update_body None_given Parents_own_token
                   token_account1 custom_token_id 5 )
                []
            ]
        ]
    in
    let check_token_balance k balance =
      [%test_eq: Currency.Balance.t]
        (ledger_get_exn ledger
           (Public_key.compress k.Keypair.public_key)
           custom_token_id )
          .balance
        (Currency.Balance.of_nanomina_int_exn balance)
    in
    execute_zkapp_command_transaction create_token ;
    (* Check that token_owner exists *)
    ignore (ledger_get_exn ledger token_owner_pk Token_id.default : Account.t) ;
    execute_zkapp_command_transaction token_minting ;
    check_token_balance token_account1 100 ;
    execute_zkapp_command_transaction token_transfers ;
    check_token_balance token_account1 65 ;
    check_token_balance token_account2 35
  in
  Ledger_inner.with_ledger ~depth ~f:(fun ledger ->
      Init_ledger.init
        (module Ledger_inner)
        [| keypair_and_amounts.(0); keypair_and_amounts.(1) |]
        ledger ;
      main ledger )

let%test_unit "zkapp_command payment test" =
  let open Mina_transaction_logic.For_tests in
  let module L = Ledger_inner in
  let constraint_constants =
    { Genesis_constants.For_unit_tests.Constraint_constants.t with
      account_creation_fee = Currency.Fee.of_nanomina_int_exn 1
    }
  in
  Quickcheck.test ~trials:1 Test_spec.gen ~f:(fun { init_ledger; specs } ->
      let ts1 : Signed_command.t list = List.map specs ~f:command_send in
      let ts2 : Zkapp_command.t list =
        List.map specs ~f:(fun s ->
            let use_full_commitment =
              Quickcheck.random_value Bool.quickcheck_generator
            in
            account_update_send ~use_full_commitment s )
      in
      L.with_ledger ~depth ~f:(fun l1 ->
          L.with_ledger ~depth ~f:(fun l2 ->
              Init_ledger.init (module L) init_ledger l1 ;
              Init_ledger.init (module L) init_ledger l2 ;
              let open Result.Let_syntax in
              let%bind () =
                iter_err ts1 ~f:(fun t ->
                    apply_user_command_unchecked l1 t ~constraint_constants
                      ~txn_global_slot )
              in
              let%bind () =
                iter_err ts2 ~f:(fun t ->
                    let%bind res, _ =
                      apply_zkapp_command_unchecked ~signature_kind l2 t
                        ~constraint_constants ~global_slot:txn_global_slot
                        ~state_view:view
                    in
                    match res.command.status with
                    | Transaction_status.Applied ->
                        Ok ()
                    | Transaction_status.Failed failure ->
                        Or_error.error_string
                          (Yojson.Safe.pretty_to_string
                             (Transaction_status.Failure.Collection.to_yojson
                                failure ) ) )
              in
              let accounts =
                List.concat_map ~f:Zkapp_command.accounts_referenced ts2
              in
              (* TODO: Hack. The nonces are inconsistent between the 2
                 versions. See the comment in
                 [Mina_transaction_logic.For_tests.account_update_send] for more info.
              *)
              L.iteri l1 ~f:(fun index account ->
                  L.set_at_index_exn l1 index
                    { account with
                      nonce =
                        account.nonce |> Mina_numbers.Account_nonce.to_uint32
                        |> Unsigned.UInt32.(mul (of_int 2))
                        |> Mina_numbers.Account_nonce.to_uint32
                    } ) ;
              test_eq (module L) accounts l1 l2 ) )
      |> Or_error.ok_exn )

let%test_unit "user_command application on masked ledger" =
  let open Mina_transaction_logic.For_tests in
  let module L = Ledger_inner in
  let constraint_constants =
    { Genesis_constants.For_unit_tests.Constraint_constants.t with
      account_creation_fee = Currency.Fee.of_nanomina_int_exn 1
    }
  in
  Quickcheck.test ~trials:1 Test_spec.gen ~f:(fun { init_ledger; specs } ->
      let cmds = List.map specs ~f:command_send in
      L.with_ledger ~depth ~f:(fun l ->
          Init_ledger.init (module L) init_ledger l ;
          let init_merkle_root = L.merkle_root l in
          let m =
            Maskable.register_mask
              (Any_ledger.cast (module L) l)
              (Mask.create ~depth:(L.depth l) ())
          in
          let () =
            iter_err cmds
              ~f:
                (apply_user_command_unchecked ~constraint_constants
                   ~txn_global_slot l )
            |> Or_error.ok_exn
          in
          assert (not (Ledger_hash.equal init_merkle_root (L.merkle_root l))) ;
          (*Parent updates reflected in child masks*)
          assert (Ledger_hash.equal (L.merkle_root l) (L.merkle_root m)) ) )

let%test_unit "zkapp_command application on masked ledger" =
  let open Mina_transaction_logic.For_tests in
  let module L = Ledger_inner in
  let constraint_constants =
    { Genesis_constants.For_unit_tests.Constraint_constants.t with
      account_creation_fee = Currency.Fee.of_nanomina_int_exn 1
    }
  in
  Quickcheck.test ~trials:1 Test_spec.gen ~f:(fun { init_ledger; specs } ->
      let cmds =
        List.map specs ~f:(fun spec ->
            let use_full_commitment =
              Quickcheck.random_value Bool.quickcheck_generator
            in
            account_update_send ~use_full_commitment ~double_sender_nonce:false
              spec )
      in
      L.with_ledger ~depth ~f:(fun l ->
          Init_ledger.init (module L) init_ledger l ;
          let init_merkle_root = L.merkle_root l in
          let m =
            Maskable.register_mask
              (Any_ledger.cast (module L) l)
              (Mask.create ~depth:(L.depth l) ())
          in
          let () =
            iter_err cmds
              ~f:
                (apply_zkapp_command_unchecked ~signature_kind
                   ~constraint_constants ~global_slot:txn_global_slot
                   ~state_view:view l )
            |> Or_error.ok_exn
          in
          assert (not (Ledger_hash.equal init_merkle_root (L.merkle_root l))) ;
          (*Parent updates reflected in child masks*)
          assert (Ledger_hash.equal (L.merkle_root l) (L.merkle_root m)) ) )

let%test_unit "user_command application on converting ledger" =
  let open Mina_transaction_logic.For_tests in
  let module L = Ledger_inner in
  let constraint_constants =
    { Genesis_constants.For_unit_tests.Constraint_constants.t with
      account_creation_fee = Currency.Fee.of_nanomina_int_exn 1
    }
  in
  let logger = Logger.create () in
  Quickcheck.test ~trials:1 Test_spec.gen ~f:(fun { init_ledger; specs } ->
      let cmds = List.map specs ~f:command_send in
      L.Converting_for_tests.with_converting_ledger_exn ~logger ~depth
        ~f:(fun (l, cl) ->
          Init_ledger.init (module L) init_ledger l ;
          let init_merkle_root = L.merkle_root l in
          let init_cl_merkle_root = Hardfork_db.merkle_root cl in
          let () =
            iter_err cmds
              ~f:
                (apply_user_command_unchecked ~constraint_constants
                   ~txn_global_slot l )
            |> Or_error.ok_exn
          in
          (* Assert that the ledger and the converting ledger are non-empty *)
          assert (not (Ledger_hash.equal init_merkle_root (L.merkle_root l))) ;
          L.commit l ;
          assert (
            not
              (Ledger_hash.equal init_cl_merkle_root
                 (Hardfork_db.merkle_root cl) ) ) ;
          (* Assert that the converted ledger has the same accounts as the first one, up to conversion *)
          L.iteri l ~f:(fun index account ->
              let account_converted = Hardfork_db.get_at_index_exn cl index in
              assert (
                Mina_base.Account.Hardfork.(
                  equal
                    (Account.Hardfork.migrate_to_mesa
                       ~hardfork_slot:
                         Mina_numbers.Global_slot_since_genesis.zero account )
                    account_converted) ) ) ;
          (* Assert that the converted ledger doesn't have anything "extra" compared to the primary ledger *)
          Hardfork_db.iteri cl ~f:(fun index account_converted ->
              let account = L.get_at_index_exn l index in
              assert (
                Mina_base.Account.Key.(
                  equal
                    (Mina_base.Account.public_key account)
                    account_converted.public_key.curve_point) ) ) ) )
