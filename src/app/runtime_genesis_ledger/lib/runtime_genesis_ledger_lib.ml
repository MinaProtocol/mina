open Mina_base

(* The account format of the ledger in the config, which sets the conversion to
   this binary's format and whether the root can be checked. *)
module Source = struct
  type t =
    | Berkeley of Mina_numbers.Global_slot_since_genesis.t option
        (** Berkeley -> Mesa: [slot_reduction_update] at the hardfork slot, when
            one is given; without one the accounts stay as they are. *)
    | Current
        (** The accounts are in this binary's format: they are loaded verbatim,
            and their root must be the hash that the config gives. *)
    | Mesa
        (** Mesa -> a later account format: the config parser upgrades each
            account, because it drops [zkapp.zkapp_version], and the timing does
            not change. [check_mesa_config] makes sure that the parser drops no
            other key. This binary does not hash Mesa accounts, so the root is
            not checked here: the Mesa tool must check it. *)
end

let convert_account ~(source : Source.t) (account : Account.t) : Account.t =
  match source with
  | Current | Mesa | Berkeley None ->
      account
  | Berkeley (Some hardfork_slot) ->
      Account.slot_reduction_update ~hardfork_slot account

(* The runtime config parser keeps only the keys of this binary's account
   layout, and drops all other keys without an error. A Mesa account has one
   key that this layout does not have: [zkapp.zkapp_version]. The result is the
   keys of one account in the config that the parser drops, other than that
   one. Nested objects that the parser does not strip (for example
   [permissions.set_verification_key]) reject an unknown key themselves. *)
let unknown_mesa_account_keys (account : Yojson.Safe.t) : string list =
  let open Core_kernel in
  let module Layout = Runtime_config.Json_layout.Accounts.Single in
  let unknown ?(prefix = "") ?(dropped = []) ~known = function
    | `Assoc fields ->
        List.filter_map fields ~f:(fun (key, _) ->
            if
              Array.mem known key ~equal:String.equal
              || List.mem dropped key ~equal:String.equal
            then None
            else Some (prefix ^ key) )
    | _ ->
        []
  in
  match account with
  | `Assoc fields ->
      unknown ~known:Layout.fields account
      @ List.concat_map fields ~f:(fun (key, value) ->
            match key with
            | "timing" ->
                unknown ~prefix:"timing." ~known:Layout.Timed.fields value
            | "permissions" ->
                unknown ~prefix:"permissions." ~known:Layout.Permissions.fields
                  value
            | "zkapp" ->
                unknown ~prefix:"zkapp." ~dropped:[ "zkapp_version" ]
                  ~known:Layout.Zkapp_account.fields value
            | _ ->
                [] )
  | _ ->
      []

(* An error when an account of a ledger in the config [json] has a key that
   [unknown_mesa_account_keys] gives: the parser would drop it, and the
   account would lose data without an error. *)
let check_mesa_config (json : Yojson.Safe.t) : unit Core_kernel.Or_error.t =
  let open Core_kernel in
  let rec find json = function
    | [] ->
        Some json
    | key :: path -> (
        match json with
        | `Assoc fields ->
            Option.bind (List.Assoc.find fields key ~equal:String.equal)
              ~f:(fun json -> find json path)
        | _ ->
            None )
  in
  let ledgers =
    [ ("ledger", [ "ledger"; "accounts" ])
    ; ("staking", [ "epoch_data"; "staking"; "accounts" ])
    ; ("next", [ "epoch_data"; "next"; "accounts" ])
    ]
  in
  let problems =
    List.concat_map ledgers ~f:(fun (name, path) ->
        match find json path with
        | Some (`List accounts) ->
            List.concat_mapi accounts ~f:(fun index account ->
                let pk =
                  match find account [ "pk" ] with
                  | Some (`String pk) ->
                      pk
                  | _ ->
                      "no pk"
                in
                List.map (unknown_mesa_account_keys account) ~f:(fun key ->
                    sprintf "%s account %d (%s): %s" name index pk key ) )
        | _ ->
            [] )
  in
  match problems with
  | [] ->
      Ok ()
  | _ ->
      let shown = 10 in
      Or_error.errorf
        "The Mesa config has %d account keys that this binary's account layout \
         does not have, and that the config parser would drop. Only \
         zkapp.zkapp_version is expected. %s%s"
        (List.length problems)
        (String.concat ~sep:"; " (List.take problems shown))
        (if List.length problems > shown then "; ..." else "")

let logger = Logger.create ()

let ledger_of_accounts ~depth accounts =
  let packed =
    Genesis_ledger_helper.Ledger.packed_genesis_ledger_of_accounts ~logger
      ~depth ~genesis_backing_type:Stable_db
      (lazy (Core_kernel.List.map accounts ~f:(fun account -> (None, account))))
  in
  Lazy.force (Genesis_ledger.Packed.t packed)

(* [expected_hash] is the [hash] the config gives for [accounts]: the root of
   the accounts as listed, before padding. Token symbols and zkApp URIs are
   arbitrary bytes, so a tool that handled the config as text on the way can
   have changed an account; then the two roots disagree, and a mismatch is
   fatal. Only a [Current] source lists accounts in this binary's account
   format; the root of a Berkeley or Mesa ledger cannot be recomputed here, so
   those sources are not checked. *)
let load_ledger ~ignore_missing_fields ~pad_app_state ~(source : Source.t)
    ~depth ~name ?expected_hash (accounts : Runtime_config.Accounts.t) =
  let open Core_kernel in
  let to_account ~pad_app_state =
    Runtime_config.Accounts.Single.to_account ~ignore_missing_fields
      ~pad_app_state
  in
  let converted =
    List.map accounts ~f:(fun account ->
        to_account ~pad_app_state account |> convert_account ~source )
  in
  let ledger = ledger_of_accounts ~depth converted in
  match (source, expected_hash) with
  | Current, Some expected_hash ->
      let open Or_error.Let_syntax in
      let%bind expected =
        Or_error.try_with (fun () ->
            Ledger_hash.of_base58_check_exn expected_hash )
        |> Or_error.tag ~tag:(sprintf "%s: invalid hash %s" name expected_hash)
      in
      let%bind actual =
        let%map source =
          Or_error.try_with (fun () ->
              List.map accounts ~f:(to_account ~pad_app_state:false) )
          |> Or_error.tag
               ~tag:(sprintf "%s: accounts are not in the target format" name)
        in
        Mina_ledger.Ledger.merkle_root
          ( if List.equal Account.equal source converted then ledger
          else ledger_of_accounts ~depth source )
      in
      if Ledger_hash.equal expected actual then Ok ledger
      else
        Or_error.errorf
          "%s: the config gives hash %s, but its accounts hash to %s; the \
           account data is not the source ledger"
          name expected_hash
          (Ledger_hash.to_base58_check actual)
  | (Current | Mesa | Berkeley _), _ ->
      Ok ledger

let%test_module "vesting conversion" =
  ( module struct
    let hardfork_slot = Mina_numbers.Global_slot_since_genesis.of_int 10

    (* A timed account whose cliff is in the future relative to [hardfork_slot]
       ("not yet vesting"), so it is actively vesting and
       [slot_reduction_update] is guaranteed to re-base its timing (doubling the
       vesting period and pushing the cliff). Balances are irrelevant to this
       branch, so they are left at zero. *)
    let timed_account =
      { Account.empty with
        timing =
          Account.Timing.Timed
            { initial_minimum_balance = Currency.Balance.zero
            ; cliff_time = Mina_numbers.Global_slot_since_genesis.of_int 100
            ; cliff_amount = Currency.Amount.zero
            ; vesting_period = Mina_numbers.Global_slot_span.of_int 10
            ; vesting_increment = Currency.Amount.zero
            }
      }

    let berkeley = Account.slot_reduction_update ~hardfork_slot timed_account

    (* Guards the rest of the suite: the Berkeley -> Mesa re-base must actually
       change this account, otherwise the identity-vs-berkeley assertions below
       would pass vacuously. *)
    let%test "slot_reduction_update is non-trivial on a vesting account" =
      not (Account.equal timed_account berkeley)

    (* An account in this binary's format stays as it is. *)
    let%test "current source leaves the account untouched" =
      Account.equal timed_account
        (convert_account ~source:Current timed_account)

    (* Mesa -> later: the timing does not change. *)
    let%test "Mesa source leaves the timing untouched" =
      Account.equal timed_account (convert_account ~source:Mesa timed_account)

    (* Berkeley -> Mesa: applies the slot-reduction re-base. *)
    let%test "berkeley conversion re-bases the account" =
      Account.equal berkeley
        (convert_account ~source:(Berkeley (Some hardfork_slot)) timed_account)

    (* Without a hardfork slot the (default) Berkeley path is already identity. *)
    let%test "no hardfork slot is identity" =
      Account.equal timed_account
        (convert_account ~source:(Berkeley None) timed_account)
  end )

let%test_module "source ledger hash" =
  ( module struct
    open Core_kernel

    let depth = 10

    let pk () =
      Signature_lib.Public_key.compress
        (Signature_lib.Keypair.create ()).public_key

    let account_with_symbol token_symbol =
      let account =
        Account.create
          (Account_id.create (pk ()) Token_id.default)
          (Currency.Balance.of_nanomina_int_exn 1_000)
      in
      { account with token_symbol }

    let accounts = [ account_with_symbol "\xff"; account_with_symbol "" ]

    let root accounts =
      Ledger_hash.to_base58_check
        (Mina_ledger.Ledger.merkle_root (ledger_of_accounts ~depth accounts))

    let config accounts =
      List.map accounts ~f:(fun a ->
          Runtime_config.Accounts.Single.of_account a |> Or_error.ok_exn )

    let load ?expected_hash ?(source = Source.Current) accounts =
      load_ledger ~ignore_missing_fields:false ~pad_app_state:false ~source
        ~depth ~name:"ledger" ?expected_hash accounts

    let%test "correct ledger hash on a non-UTF-8 token symbol" =
      Or_error.is_ok (load ~expected_hash:(root accounts) (config accounts))

    let%test "a token symbol with changed bytes is rejected" =
      let changed =
        List.map accounts ~f:(fun a ->
            if String.equal a.token_symbol "\xff" then
              { a with token_symbol = "\xef\xbf\xbd" }
            else a )
      in
      Or_error.is_error (load ~expected_hash:(root accounts) (config changed))

    let%test "without a hash nothing is checked" =
      Or_error.is_ok (load (config accounts))

    let%test "an invalid hash is rejected" =
      Or_error.is_error (load ~expected_hash:"not-a-hash" (config accounts))

    (* A Berkeley ledger's root cannot be recomputed by this binary. *)
    let%test "a Berkeley -> Mesa conversion is not checked" =
      Or_error.is_ok
        (load
           ~expected_hash:(root [ account_with_symbol "" ])
           ~source:
             (Berkeley (Some (Mina_numbers.Global_slot_since_genesis.of_int 10)))
           (config accounts) )

    (* A Mesa ledger's root cannot be recomputed by this binary either. *)
    let%test "a Mesa source is not checked" =
      Or_error.is_ok
        (load
           ~expected_hash:(root [ account_with_symbol "" ])
           ~source:Mesa (config accounts) )

    (* The same hash is rejected when the accounts must be in this format. *)
    let%test "the same hash is rejected for a current source" =
      Or_error.is_error
        (load
           ~expected_hash:(root [ account_with_symbol "" ])
           (config accounts) )
  end )

let%test_module "Mesa source" =
  ( module struct
    open Core_kernel

    (* A Mesa account has 8 app_state elements; [pad_app_state] fills the
       others with zeros. *)
    let mesa_app_state_size = 8

    let zkapp_version = Mina_numbers.Zkapp_version.of_int 2

    (* The account in this binary's format that the Mesa account below
       becomes: a timed zkApp account with a verification key. *)
    let account : Account.t =
      let pk =
        Signature_lib.Public_key.compress
          (Signature_lib.Keypair.create ()).public_key
      in
      let account =
        Account.create
          (Account_id.create pk Token_id.default)
          (Currency.Balance.of_nanomina_int_exn 1_000_000)
      in
      { account with
        nonce = Mina_numbers.Account_nonce.of_int 3
      ; timing =
          Account.Timing.Timed
            { initial_minimum_balance =
                Currency.Balance.of_nanomina_int_exn 1_000
            ; cliff_time = Mina_numbers.Global_slot_since_genesis.of_int 100
            ; cliff_amount = Currency.Amount.of_nanomina_int_exn 10
            ; vesting_period = Mina_numbers.Global_slot_span.of_int 10
            ; vesting_increment = Currency.Amount.of_nanomina_int_exn 1
            }
      ; zkapp =
          Some
            { Zkapp_account.default with
              app_state =
                Zkapp_state.V.init ~f:(fun i ->
                    if i < mesa_app_state_size then
                      Snark_params.Tick.Field.of_int (i + 1)
                    else Snark_params.Tick.Field.zero )
            ; verification_key =
                Some
                  (With_hash.of_data Side_loaded_verification_key.dummy
                     ~hash_data:Verification_key_wire.digest_vk )
            ; proved_state = true
            ; zkapp_uri = "https://example.com"
            }
      }

    (* The same account in the Mesa format. *)
    let mesa_account : Account.Stable.V3.t =
      { public_key = account.public_key
      ; token_id = account.token_id
      ; token_symbol = account.token_symbol
      ; balance = account.balance
      ; nonce = account.nonce
      ; receipt_chain_hash = account.receipt_chain_hash
      ; delegate = account.delegate
      ; voting_for = account.voting_for
      ; timing = account.timing
      ; permissions = account.permissions
      ; zkapp =
          Option.map account.zkapp
            ~f:(fun (zkapp : Zkapp_account.t) : Zkapp_account.Stable.V3.t ->
              { app_state = zkapp.app_state
              ; verification_key = zkapp.verification_key
              ; zkapp_version
              ; action_state = zkapp.action_state
              ; last_action_slot = zkapp.last_action_slot
              ; proved_state = zkapp.proved_state
              ; zkapp_uri = zkapp.zkapp_uri
              } )
      }

    let map_field json ~key ~f =
      match json with
      | `Assoc fields ->
          `Assoc
            (List.map fields ~f:(fun (k, value) ->
                 if String.equal k key then (k, f value) else (k, value) ) )
      | json ->
          json

    let add_field json ~key ~value =
      match json with
      | `Assoc fields ->
          `Assoc (fields @ [ (key, value) ])
      | json ->
          json

    (* The account as a Mesa daemon writes it to a config: 8 app_state
       elements and a [zkapp_version]. *)
    let mesa_json : Yojson.Safe.t =
      Runtime_config.Accounts.Single.of_account account
      |> Or_error.ok_exn |> Runtime_config.Accounts.Single.to_yojson
      |> map_field ~key:"zkapp" ~f:(fun zkapp ->
             zkapp
             |> map_field ~key:"app_state" ~f:(function
                  | `List app_state ->
                      `List (List.take app_state mesa_app_state_size)
                  | json ->
                      json )
             |> add_field ~key:"zkapp_version"
                  ~value:(Mina_numbers.Zkapp_version.to_yojson zkapp_version) )

    let parse json =
      Runtime_config.Accounts.Single.of_yojson json
      |> Result.ok_or_failwith
      |> Runtime_config.Accounts.Single.to_account ~pad_app_state:true

    (* Guards the next test: the input is in the Mesa format. *)
    let%test "the Mesa account has a zkapp_version and 8 app_state elements" =
      match mesa_json with
      | `Assoc fields -> (
          match List.Assoc.find fields "zkapp" ~equal:String.equal with
          | Some (`Assoc zkapp) -> (
              List.Assoc.mem zkapp "zkapp_version" ~equal:String.equal
              &&
              match List.Assoc.find zkapp "app_state" ~equal:String.equal with
              | Some (`List app_state) ->
                  List.length app_state = mesa_app_state_size
              | _ ->
                  false )
          | _ ->
              false )
      | _ ->
          false

    (* The parser, not [convert_account], upgrades a Mesa account. When the
       upgrade in [Account.Stable.V3.to_latest] changes, the parser must
       change with it. *)
    let%test "the parser upgrades a Mesa account as V3.to_latest does" =
      Account.equal
        (Account.Stable.V3.to_latest mesa_account)
        (convert_account ~source:Mesa (parse mesa_json))

    let ledger_config accounts =
      `Assoc [ ("ledger", `Assoc [ ("accounts", `List accounts) ]) ]

    let staking_config accounts =
      `Assoc
        [ ( "epoch_data"
          , `Assoc
              [ ( "staking"
                , `Assoc [ ("seed", `String "x"); ("accounts", `List accounts) ]
                )
              ] )
        ]

    let%test "a Mesa config with only zkapp_version extra is accepted" =
      Or_error.is_ok (check_mesa_config (ledger_config [ mesa_json ]))

    let with_unknown_key ?nested json =
      match nested with
      | None ->
          add_field json ~key:"unknown" ~value:(`Int 1)
      | Some key ->
          map_field json ~key ~f:(add_field ~key:"unknown" ~value:(`Int 1))

    let%test "an unknown account key is rejected" =
      Or_error.is_error
        (check_mesa_config (ledger_config [ with_unknown_key mesa_json ]))

    let%test "an unknown key in timing, permissions or zkapp is rejected" =
      List.for_all [ "timing"; "permissions"; "zkapp" ] ~f:(fun nested ->
          Or_error.is_error
            (check_mesa_config
               (ledger_config [ with_unknown_key ~nested mesa_json ]) ) )

    let%test "an unknown key in an epoch ledger is rejected" =
      Or_error.is_error
        (check_mesa_config (staking_config [ with_unknown_key mesa_json ]))

    (* Only the zkApp object can have [zkapp_version]. *)
    let%test "zkapp_version outside the zkApp object is rejected" =
      Or_error.is_error
        (check_mesa_config
           (ledger_config
              [ add_field mesa_json ~key:"zkapp_version"
                  ~value:(Mina_numbers.Zkapp_version.to_yojson zkapp_version)
              ] ) )
  end )
