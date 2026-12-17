open Core_kernel
open Mina_base_import
open Snark_params.Tick

[%%versioned
module Stable = struct
  module V4 = struct
    type t =
      ( Ledger_hash.Stable.V1.t
      , Account_id.Stable.V2.t
      , Account.Stable.V4.t )
      Sparse_ledger_lib.Sparse_ledger.T.Stable.V2.t
    [@@deriving yojson, sexp]

    let to_latest = Fn.id
  end

  module V3 = struct
    type t =
      ( Ledger_hash.Stable.V1.t
      , Account_id.Stable.V2.t
      , Account.Stable.V3.t )
      Sparse_ledger_lib.Sparse_ledger.T.Stable.V2.t
    [@@deriving yojson, sexp]

    let to_latest : t -> Latest.t =
      Sparse_ledger_lib.Sparse_ledger.T.map_accounts
        ~f:Account.Stable.V3.to_latest
  end
end]

type sparse_ledger = t [@@deriving sexp, to_yojson]

module Hash = struct
  include Ledger_hash

  let merge = Ledger_hash.merge
end

module Account = struct
  include Account

  let data_hash = Fn.compose Ledger_hash.of_digest Account.digest
end

module Global_state = struct
  type t =
    { first_pass_ledger : sparse_ledger
    ; second_pass_ledger : sparse_ledger
    ; fee_excess : Currency.Amount.Signed.t
    ; supply_increase : Currency.Amount.Signed.t
    ; protocol_state : Zkapp_precondition.Protocol_state.View.t
    ; block_global_slot : Mina_numbers.Global_slot_since_genesis.t
    }
  [@@deriving sexp, to_yojson]
end

module M = Sparse_ledger_lib.Sparse_ledger.Make (Hash) (Account_id) (Account)

type account_state = [ `Added | `Existed ] [@@deriving equal]

(** Create a new 'empty' ledger.
    This ledger has an invalid root hash, and cannot be used except as a
    placeholder.
*)
let empty ~depth () = M.of_hash ~depth Outside_hash_image.t

module L = struct
  type t = M.t ref

  type location = int

  let get : t -> location -> Account.t option =
   fun t loc ->
    Option.try_with (fun () ->
        let account = M.get_exn !t loc in
        if Public_key.Compressed.(equal empty (Account.public_key account)) then
          None
        else Some account )
    |> Option.bind ~f:Fn.id

  let location_of_account : t -> Account_id.t -> location option =
   fun t id ->
    try
      let loc = M.find_index_exn !t id in
      let account = M.get_exn !t loc in
      if Public_key.Compressed.(equal empty (Account.public_key account)) then
        None
      else Some loc
    with _ -> None

  let set : t -> location -> Account.t -> unit =
   fun t loc a -> t := M.set_exn !t loc a

  let get_or_create_exn :
      t -> Account_id.t -> account_state * Account.t * location =
   fun t id ->
    let loc = M.find_index_exn !t id in
    let account = M.get_exn !t loc in
    if Public_key.Compressed.(equal empty (Account.public_key account)) then (
      let public_key = Account_id.public_key id in
      let account' : Account.t =
        { account with
          delegate = Some public_key
        ; public_key = Hashed_public_key.of_public_key public_key
        ; token_id = Account_id.token_id id
        }
      in
      set t loc account' ;
      (`Added, account', loc) )
    else (`Existed, account, loc)

  let get_or_create t id = Or_error.try_with (fun () -> get_or_create_exn t id)

  let get_or_create_account :
      t -> Account_id.t -> Account.t -> (account_state * location) Or_error.t =
   fun t id to_set ->
    Or_error.try_with (fun () ->
        let loc = M.find_index_exn !t id in
        let a = M.get_exn !t loc in
        if Public_key.Compressed.(equal empty (Account.public_key a)) then (
          set t loc to_set ;
          (`Added, loc) )
        else (`Existed, loc) )

  let create_new_account t id to_set =
    get_or_create_account t id to_set |> Or_error.map ~f:ignore

  let merkle_root : t -> Ledger_hash.t = fun t -> M.merkle_root !t

  let with_ledger : depth:int -> f:(t -> 'a) -> 'a =
   fun ~depth:_ ~f:_ -> failwith "with_ledger: not implemented"

  (** Create a new ledger mask 'on top of' the given ledger.

      Warning: For technical reasons, this mask cannot be applied directly to
      the parent ledger; instead, use
      [apply_mask parent_ledger ~masked:this_ledger] to update the parent
      ledger as necessary.
  *)
  let create_masked t = ref !t

  (** [apply_mask ledger ~masked] applies any updates in [masked] to the ledger
      [ledger]. [masked] should be created by calling [create_masked ledger].

      Warning: This function may behave unexpectedly if [ledger] was modified
      after calling [create_masked], or the given [ledger] was not used to
      create [masked].
  *)
  let apply_mask t ~masked = t := !masked

  (** Create a new 'empty' ledger.
      This ledger has an invalid root hash, and cannot be used except as a
      placeholder.
  *)
  let empty ~depth () = ref (empty ~depth ())
end

[%%define_locally
M.
  ( of_hash
  , to_yojson
  , get_exn
  , path_exn
  , set_exn
  , find_index_exn
  , add_path
  , add_wide_path_unsafe
  , merkle_root
  , iteri )]

let of_root ~depth (h : Ledger_hash.t) =
  of_hash ~depth (Ledger_hash.of_digest (h :> Random_oracle.Digest.t))

let get_or_initialize_exn account_id t idx =
  let account = get_exn t idx in
  if Public_key.Compressed.(equal empty (Account.public_key account)) then
    let public_key = Account_id.public_key account_id in
    let token_id = Account_id.token_id account_id in
    let delegate =
      (* Only allow delegation if this account is for the default token. *)
      if Token_id.(equal default) token_id then Some public_key else None
    in
    ( `Added
    , { account with
        delegate
      ; public_key = Hashed_public_key.of_public_key public_key
      ; token_id = Account_id.token_id account_id
      } )
  else (`Existed, account)

let has_locked_tokens_exn ~global_slot ~account_id t =
  let idx = find_index_exn t account_id in
  let _, account = get_or_initialize_exn account_id t idx in
  Account.has_locked_tokens ~global_slot account

let merkle_root t = Ledger_hash.of_hash (merkle_root t :> Random_oracle.Digest.t)

let depth t = M.depth t

let handler t =
  let ledger = ref t in
  let path_exn idx =
    List.map (path_exn !ledger idx) ~f:(function `Left h -> h | `Right h -> h)
  in
  stage (fun (With { request; respond }) ->
      match request with
      | Ledger_hash.Get_element idx ->
          let elt = get_exn !ledger idx in
          let path = (path_exn idx :> Random_oracle.Digest.t list) in
          respond (Provide (elt, path))
      | Ledger_hash.Get_path idx ->
          let path = (path_exn idx :> Random_oracle.Digest.t list) in
          respond (Provide path)
      | Ledger_hash.Set (idx, account) ->
          ledger := set_exn !ledger idx account ;
          respond (Provide ())
      | Ledger_hash.Find_index pk ->
          let index = find_index_exn !ledger pk in
          respond (Provide index)
      | _ ->
          unhandled )
