(* The account of the latest release, hashed as that release hashes it. *)

open Core
open Mina_base
include Account.Stable.V3

let zkapp_to_input (zkapp : Zkapp_account.Stable.V3.t) =
  let open Random_oracle.Input.Chunked in
  let f mk acc field = mk (Field.get field zkapp) :: acc in
  let fields v = field_elements (Pickles_types.Vector.to_array v) in
  Zkapp_account.Poly.Stable.V3.Fields.fold ~init:[] ~app_state:(f fields)
    ~verification_key:
      (f (fun vk ->
           field
             (Option.value_map vk
                ~default:(Zkapp_account.dummy_vk_hash ())
                ~f:With_hash.hash ) ) )
    ~zkapp_version:(f Mina_numbers.Zkapp_version.to_input)
    ~action_state:(f fields)
    ~last_action_slot:(f Mina_numbers.Global_slot_since_genesis.to_input)
    ~proved_state:
      (f (fun b ->
           packed (Snark_params.Tick.Field.(if b then one else zero), 1) ) )
    ~zkapp_uri:(f Zkapp_account.zkapp_uri_to_input)
  |> List.reduce_exn ~f:append

let zkapp_digest zkapp =
  Random_oracle.(
    hash ~init:Hash_prefix_states.zkapp_account
      (pack_input (zkapp_to_input zkapp)))

let default_zkapp : Zkapp_account.Stable.V3.t =
  let { Zkapp_account.Poly.app_state
      ; verification_key
      ; action_state
      ; last_action_slot
      ; proved_state
      ; zkapp_uri
      } =
    Zkapp_account.default
  in
  { app_state
  ; verification_key
  ; zkapp_version = Mina_numbers.Zkapp_version.zero
  ; action_state
  ; last_action_slot
  ; proved_state
  ; zkapp_uri
  }

let default_zkapp_digest = lazy (zkapp_digest default_zkapp)

let to_input (account : t) =
  let open Random_oracle.Input.Chunked in
  let f mk acc field = mk (Field.get field account) :: acc in
  let delegate =
    Option.value ~default:Signature_lib.Public_key.Compressed.empty
  in
  let zkapp_hash =
    Option.value_map ~f:zkapp_digest ~default:(Lazy.force default_zkapp_digest)
  in
  Fields.fold ~init:[]
    ~public_key:(f Signature_lib.Public_key.Compressed.to_input)
    ~token_id:(f Token_id.to_input)
    ~balance:(f Currency.Balance.to_input)
    ~token_symbol:(f Account.Token_symbol.to_input)
    ~nonce:(f Account.Nonce.to_input)
    ~receipt_chain_hash:(f Receipt.Chain_hash.to_input)
    ~delegate:
      (f (Fn.compose Signature_lib.Public_key.Compressed.to_input delegate))
    ~voting_for:(f State_hash.to_input)
    ~timing:(f Account.Timing.to_input)
    ~zkapp:(f (Fn.compose field zkapp_hash))
    ~permissions:(f Permissions.to_input)
  |> List.reduce_exn ~f:append

let digest account =
  Random_oracle.(
    hash ~init:Account.crypto_hash_prefix (pack_input (to_input account)))

(** Restores what the latest account no longer holds with the values every
    account without a history of its own has in the release. *)
let of_untouched_account
    ({ public_key
     ; token_id
     ; token_symbol
     ; balance
     ; nonce
     ; receipt_chain_hash
     ; delegate
     ; voting_for
     ; timing
     ; permissions
     ; zkapp
     } :
      Account.t ) : t =
  { public_key
  ; token_id
  ; token_symbol
  ; balance
  ; nonce
  ; receipt_chain_hash
  ; delegate
  ; voting_for
  ; timing
  ; permissions =
      Permissions.Account.to_permissions
        ~txn_version:Mina_numbers.Txn_version.mesa permissions
  ; zkapp =
      Option.map zkapp ~f:(fun zkapp ->
          { default_zkapp with
            app_state = zkapp.app_state
          ; verification_key = zkapp.verification_key
          ; action_state = zkapp.action_state
          ; last_action_slot = zkapp.last_action_slot
          ; proved_state = zkapp.proved_state
          ; zkapp_uri = zkapp.zkapp_uri
          } )
  }

let empty = of_untouched_account Account.empty

let identifier ({ public_key; token_id; _ } : t) =
  Account_id.create public_key token_id

let token ({ token_id; _ } : t) = token_id

let balance ({ balance; _ } : t) = balance
