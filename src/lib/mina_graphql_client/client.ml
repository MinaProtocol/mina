open Core_kernel
open Async
open Mina_base
open Mina_transaction

let default_node_password = "naughty blue worm"

(** Repeatedly attempt to connect to a node's GraphQL endpoint, giving up
    after [num_tries] failures.

    [deadline], if set, is an absolute wall-clock time after which the
    function exits early without further retries; the per-retry sleep
    is also bounded by the remaining time, so the call returns before
    the deadline regardless of how many retries are left.  Without this
    bound, a [num_tries=10, retry_delay_sec=30] default would make any
    caller wait up to 5 minutes against an unreachable daemon — which
    silently broke [mina-healthcheck wait --timeout 30] (took 300s
    instead of 30s) before this parameter was added. *)
let exec_graphql_request ?(num_tries = 10) ?(retry_delay_sec = 30.0)
    ?(initial_delay_sec = 0.) ?deadline ~logger ~node_uri ~query_name query_obj
    =
  let open Deferred.Let_syntax in
  let metadata =
    [ ("query", `String query_name)
    ; ("uri", `String (Uri.to_string node_uri))
    ; ("init_delay", `Float initial_delay_sec)
    ; ("query_obj", `String query_obj#query)
    ]
  in
  [%log info]
    "Attempting to send GraphQL request \"$query_obj\" to \"$uri\" after \
     $init_delay sec"
    ~metadata ;
  let past_deadline () =
    match deadline with None -> false | Some d -> Time.( >= ) (Time.now ()) d
  in
  let bounded_sleep span =
    match deadline with
    | None ->
        span
    | Some d ->
        let remaining = Time.diff d (Time.now ()) in
        if Time.Span.( <= ) remaining Time.Span.zero then Time.Span.zero
        else Time.Span.min span remaining
  in
  let deadline_failure_msg () =
    sprintf
      "GraphQL \"%s\" to \"%s\" request hit caller's deadline before succeeding"
      query_name (Uri.to_string node_uri)
  in
  let rec retry n =
    if past_deadline () then (
      [%log error] "$query to $uri exhausted caller's deadline" ~metadata ;
      Deferred.Or_error.error_string (deadline_failure_msg ()) )
    else if n <= 0 then (
      [%log error]
        "GraphQL request \"$query\" to \"$uri\" failed too many times" ~metadata ;
      Deferred.Or_error.errorf
        "GraphQL \"%s\" to \"%s\" request failed too many times" query_name
        (Uri.to_string node_uri) )
    else
      match%bind Queries.Client.query query_obj node_uri with
      | Ok result ->
          [%log info] "GraphQL request \"$query\" to \"$uri\" succeeded"
            ~metadata ;
          Deferred.Or_error.return result
      | Error (`Failed_request err_string) ->
          [%log warn]
            "GraphQL request \"$query\" to \"$uri\" failed: \"$error\" \
             ($num_tries attempts left)"
            ~metadata:
              ( metadata
              @ [ ("error", `String err_string); ("num_tries", `Int (n - 1)) ]
              ) ;
          (* Skip the retry sleep when this was the last attempt — otherwise
             a [num_tries=1] caller burns [retry_delay_sec] (~30s by default)
             waiting for a retry that will never happen.  This matters for
             the one-shot CLI subcommands, which set [num_tries:1] precisely
             to fail fast against an unreachable daemon. *)
          if n - 1 <= 0 then
            Deferred.Or_error.errorf
              "GraphQL \"%s\" to \"%s\" request failed too many times: %s"
              query_name (Uri.to_string node_uri) err_string
          else if past_deadline () then
            Deferred.Or_error.error_string (deadline_failure_msg ())
          else
            let%bind () =
              after (bounded_sleep (Time.Span.of_sec retry_delay_sec))
            in
            retry (n - 1)
      | Error (`Graphql_error err_string) ->
          [%log error]
            "GraphQL request \"$query\" to \"$uri\" returned an error: \
             \"$error\" (this is a graphql error so not retrying)"
            ~metadata:(metadata @ [ ("error", `String err_string) ]) ;
          Deferred.Or_error.error_string err_string
  in
  let%bind () = after (bounded_sleep (Time.Span.of_sec initial_delay_sec)) in
  retry num_tries

let get_peer_id ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  [%log info] "Getting node's peer_id, and the peer_ids of node's peers"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let query_obj = Queries.Query_peer_id.(make @@ makeVariables ()) in
  let%bind query_result_obj =
    exec_graphql_request ~logger ~node_uri ~query_name:"query_peer_id" query_obj
  in
  [%log info] "get_peer_id, finished exec_graphql_request" ;
  let self_id_obj = query_result_obj.daemonStatus.addrsAndPorts.peer in
  let%map self_id =
    match self_id_obj with
    | None ->
        Deferred.Or_error.error_string "Peer not found"
    | Some peer ->
        return peer.peerId
  in
  let peers = query_result_obj.daemonStatus.peers |> Array.to_list in
  let peer_ids = List.map peers ~f:(fun peer -> peer.peerId) in
  [%log info] "get_peer_id, result of graphql query (self_id,[peers]) (%s,%s)"
    self_id
    (String.concat ~sep:" " peer_ids) ;
  (self_id, peer_ids)

let get_network_id ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  [%log info] "Getting network ID from daemon"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let query_obj = Queries.Query_network_id.(make @@ makeVariables ()) in
  let%map query_result_obj =
    exec_graphql_request ~logger ~node_uri ~query_name:"query_network_id"
      query_obj
  in
  let res = query_result_obj.networkID in
  [%log info] "network_id, result of graphql query = %s" res ;
  res

let get_fork_config ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  [%log info] "Getting fork_config from daemon"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let query_obj = Queries.Genesis_ledger_export.(make @@ makeVariables ()) in
  let%map query_result_obj =
    exec_graphql_request ~logger ~node_uri ~query_name:"query_fork_config"
      query_obj
  in
  (* fork_config is declared as a JSON scalar; return it as Yojson.Safe.t *)
  (query_result_obj.fork_config :> Yojson.Safe.t)

(** Submit an arbitrary GraphQL document (no typed parsing).

    Returns the raw JSON response body as [Yojson.Safe.t] on success. Treats
    HTTP non-2xx and responses containing an [errors] field as errors so
    callers (and `set -e` bash) can detect GraphQL failures. *)
let send_raw_query ~logger node_uri ~query =
  let open Deferred.Let_syntax in
  [%log info] "Sending raw GraphQL query"
    ~metadata:
      [ ("node_uri", `String (Uri.to_string node_uri))
      ; ("query", `String query)
      ] ;
  let body_string =
    Yojson.Safe.to_string (`Assoc [ ("query", `String query) ])
  in
  let headers =
    Cohttp.Header.of_list
      [ ("Accept", "application/json"); ("Content-Type", "application/json") ]
  in
  match%bind
    Deferred.Or_error.try_with ~extract_exn:true (fun () ->
        Cohttp_async.Client.post ~headers
          ~body:(Cohttp_async.Body.of_string body_string)
          node_uri )
  with
  | Error e ->
      Deferred.return (Error e)
  | Ok (response, body) ->
      let%bind body_str = Cohttp_async.Body.to_string body in
      let status_code =
        Cohttp.Code.code_of_status (Cohttp_async.Response.status response)
      in
      if status_code < 200 || status_code >= 300 then
        Deferred.Or_error.errorf "Status code %d -- %s" status_code body_str
      else
        let parsed =
          try Ok (Yojson.Safe.from_string body_str)
          with exn ->
            Or_error.errorf "Failed to parse response as JSON: %s -- body: %s"
              (Exn.to_string exn) body_str
        in
        Deferred.return
          (Or_error.bind parsed ~f:(fun json ->
               match json with
               | `Assoc kvs when List.Assoc.mem kvs ~equal:String.equal "errors"
                 ->
                   let errors =
                     List.Assoc.find_exn kvs ~equal:String.equal "errors"
                   in
                   Or_error.errorf "GraphQL errors: %s"
                     (Yojson.Safe.to_string errors)
               | _ ->
                   Ok json ) )

let get_global_slot_since_hard_fork ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  [%log info] "Getting global slot since hard fork from daemon status"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let query_obj =
    Queries.Global_slot_since_hard_fork.(make @@ makeVariables ())
  in
  let%map query_result_obj =
    exec_graphql_request ~logger ~node_uri
      ~query_name:"global_slot_since_hard_fork" query_obj
  in
  [%log info] "global_slot_since_hard_fork, finished exec_graphql_request" ;
  let res : Mina_numbers.Global_slot_since_hard_fork.t =
    query_result_obj.daemonStatus.consensusTimeNow.globalSlot
  in
  [%log info] "global_slot_since_hard_fork, result of graphql query = %s"
    (Mina_numbers.Global_slot_since_hard_fork.to_string res) ;
  res

let get_best_chain ?max_length ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  let query = Queries.Best_chain.(make @@ makeVariables ?max_length ()) in
  let%bind result =
    exec_graphql_request ~logger ~node_uri ~query_name:"best_chain" query
  in
  match result.bestChain with
  | None | Some [||] ->
      Deferred.Or_error.error_string "failed to get best chains"
  | Some chain ->
      return
      @@ List.map
           ~f:(fun block ->
             Types.
               { state_hash = block.stateHash
               ; command_transaction_count = block.commandTransactionCount
               ; creator_pk =
                   ( match block.creatorAccount.publicKey with
                   | `String pk ->
                       pk
                   | _ ->
                       "unknown" )
               ; height = block.protocolState.consensusState.blockHeight
               ; global_slot_since_genesis =
                   block.protocolState.consensusState.slotSinceGenesis
               ; global_slot_since_hard_fork =
                   block.protocolState.consensusState.slot
               } )
           (Array.to_list chain)

let get_account ~logger node_uri ~account_id =
  let pk = Mina_base.Account_id.public_key account_id in
  let token = Mina_base.Account_id.token_id account_id in
  [%log info] "Getting account"
    ~metadata:[ ("pub_key", Signature_lib.Public_key.Compressed.to_yojson pk) ] ;
  let get_account_obj =
    Queries.Account.(
      make
      @@ makeVariables
           ~public_key:(Graphql_lib.Encoders.public_key pk)
           ~token:(Graphql_lib.Encoders.token token)
           ())
  in
  exec_graphql_request ~logger ~node_uri ~query_name:"get_account_graphql"
    get_account_obj

(* The exact bytes of the token symbol and the zkApp URI. Needs a daemon that has
   these fields: [get_account] does not. *)
let get_account_bytes ~logger node_uri ~account_id =
  let pk = Mina_base.Account_id.public_key account_id in
  let token = Mina_base.Account_id.token_id account_id in
  let query =
    Queries.Account_bytes.(
      make
      @@ makeVariables
           ~public_key:(Graphql_lib.Encoders.public_key pk)
           ~token:(Graphql_lib.Encoders.token token)
           ())
  in
  exec_graphql_request ~logger ~node_uri ~query_name:"get_account_bytes_graphql"
    query

let get_account_data ~logger node_uri ~account_id =
  let open Deferred.Or_error.Let_syntax in
  let public_key = Mina_base.Account_id.public_key account_id in
  let token = Mina_base.Account_id.token_id account_id in
  [%log info] "Getting account data, which is its balances and nonce"
    ~metadata:
      [ ("pub_key", Signature_lib.Public_key.Compressed.to_yojson public_key) ] ;
  let%bind account_obj = get_account ~logger node_uri ~account_id in
  match account_obj.account with
  | None ->
      Deferred.Or_error.errorf
        !"Account with Account id %{sexp:Mina_base.Account_id.t}, public_key \
          %s, and token %s not found"
        account_id
        (Signature_lib.Public_key.Compressed.to_string public_key)
        (Mina_base.Token_id.to_string token)
  | Some acc ->
      return
        Types.
          { nonce =
              Option.value_exn
                ~message:
                  "the nonce from get_balance is None, which should be \
                   impossible"
                acc.nonce
          ; inferred_nonce = acc.inferredNonce
          ; total_balance = acc.balance.total
          ; delegate = acc.delegate
          ; liquid_balance_opt = acc.balance.liquid
          ; locked_balance_opt = acc.balance.locked
          }

let permissions_of_account_permissions account_permissions :
    Mina_base.Permissions.Account.t =
  (* the polymorphic variants come from Partial_accounts.auth_required in Mina_graphql *)
  let to_auth_required = function
    | `Either ->
        Mina_base.Permissions.Auth_required.Either
    | `Impossible ->
        Impossible
    | `None ->
        None
    | `Proof ->
        Proof
    | `Signature ->
        Signature
  in
  let open Queries.Account in
  { edit_action_state = to_auth_required account_permissions.editActionState
  ; edit_state = to_auth_required account_permissions.editState
  ; increment_nonce = to_auth_required account_permissions.incrementNonce
  ; receive = to_auth_required account_permissions.receive
  ; send = to_auth_required account_permissions.send
  ; access = to_auth_required account_permissions.access
  ; set_delegate = to_auth_required account_permissions.setDelegate
  ; set_permissions = to_auth_required account_permissions.setPermissions
  ; set_zkapp_uri = to_auth_required account_permissions.setZkappUri
  ; set_token_symbol = to_auth_required account_permissions.setTokenSymbol
  ; set_verification_key =
      to_auth_required account_permissions.setVerificationKey
  ; set_voting_for = to_auth_required account_permissions.setVotingFor
  ; set_timing = to_auth_required account_permissions.setTiming
  }

let get_account_permissions ~logger t ~account_id =
  let open Deferred.Or_error in
  let open Let_syntax in
  let%bind account_obj = get_account ~logger t ~account_id in
  match account_obj.account with
  | Some account -> (
      match account.permissions with
      | Some ledger_permissions ->
          return @@ permissions_of_account_permissions ledger_permissions
      | None ->
          fail (Error.of_string "Could not get permissions from ledger account")
      )
  | None ->
      fail (Error.of_string "Could not get account from ledger")

(** return a Account_update.Update.t with all fields `Set` to the
   value in the account, or `Keep` if value unavailable,
   as if this update had been applied to the account
*)
let get_account_update ~logger t ~account_id =
  let open Deferred.Or_error in
  let open Let_syntax in
  let%bind account_obj = get_account ~logger t ~account_id in
  let%bind bytes_obj = get_account_bytes ~logger t ~account_id in
  match (account_obj.account, bytes_obj.account) with
  | Some account, Some exact ->
      let open Mina_base.Zkapp_basic.Set_or_keep in
      let%bind app_state =
        match account.zkappState with
        | Some strs ->
            let fields =
              Array.to_list strs |> Base.List.map ~f:(fun s -> Set s)
            in
            return (Mina_base.Zkapp_state.V.of_list_exn fields)
        | None ->
            fail
              (Error.of_string
                 (sprintf
                    "Expected zkApp account with an app state for public key %s"
                    (Signature_lib.Public_key.Compressed.to_base58_check
                       (Mina_base.Account_id.public_key account_id) ) ) )
      in
      let%bind delegate =
        match account.delegate with
        | Some s ->
            return (Set s)
        | None ->
            fail (Error.of_string "Expected delegate in account")
      in
      let%bind verification_key =
        match account.verificationKey with
        | Some vk_obj ->
            let data = vk_obj.verificationKey in
            let hash = vk_obj.hash in
            return (Set ({ data; hash } : _ With_hash.t))
        | None ->
            fail
              (Error.of_string
                 (sprintf
                    "Expected zkApp account with a verification key for \
                     public_key %s"
                    (Signature_lib.Public_key.Compressed.to_base58_check
                       (Mina_base.Account_id.public_key account_id) ) ) )
      in
      let%bind permissions =
        match account.permissions with
        | Some perms ->
            return
            @@ Set
                 (Mina_base.Permissions.Update.of_account
                    (Mina_base.Permissions.Account.to_permissions
                       ~txn_version:Mina_numbers.Txn_version.current
                       (permissions_of_account_permissions perms) ) )
        | None ->
            fail (Error.of_string "Expected permissions in account")
      in
      let%bind zkapp_uri =
        match exact.zkappUriBytes with
        | Some uri ->
            return @@ Set (Graphql_lib.Arbitrary_bytes.of_hex uri.hex)
        | None ->
            fail (Error.of_string "Expected zkApp URI in account")
      in
      let%bind token_symbol =
        match exact.tokenSymbolBytes with
        | Some symbol ->
            return @@ Set (Graphql_lib.Arbitrary_bytes.of_hex symbol.hex)
        | None ->
            fail (Error.of_string "Expected token symbol in account")
      in
      let%bind timing =
        let timing = account.timing in
        let cliff_amount = timing.cliffAmount in
        let cliff_time = timing.cliffTime in
        let vesting_period = timing.vestingPeriod in
        let vesting_increment = timing.vestingIncrement in
        let initial_minimum_balance = timing.initialMinimumBalance in
        match
          ( cliff_amount
          , cliff_time
          , vesting_period
          , vesting_increment
          , initial_minimum_balance )
        with
        | None, None, None, None, None ->
            return @@ Keep
        | Some amt, Some tm, Some period, Some incr, Some bal ->
            let cliff_amount = amt in
            let%bind cliff_time =
              match tm with
              | `String s ->
                  return @@ Mina_numbers.Global_slot_since_genesis.of_string s
              | _ ->
                  fail
                    (Error.of_string
                       "Expected string for cliff time in account timing" )
            in
            let%bind vesting_period =
              match period with
              | `String s ->
                  return @@ Mina_numbers.Global_slot_span.of_string s
              | _ ->
                  fail
                    (Error.of_string
                       "Expected string for vesting period in account timing" )
            in
            let vesting_increment = incr in
            let initial_minimum_balance = bal in
            return
              (Set
                 ( { initial_minimum_balance
                   ; cliff_amount
                   ; cliff_time
                   ; vesting_period
                   ; vesting_increment
                   }
                   : Mina_base.Account_update.Update.Timing_info.t ) )
        | _ ->
            fail (Error.of_string "Some pieces of account timing are missing")
      in
      let%bind voting_for =
        match account.votingFor with
        | Some s ->
            return @@ Set s
        | None ->
            fail (Error.of_string "Expected voting-for state hash in account")
      in
      return
        ( { app_state
          ; delegate
          ; verification_key
          ; permissions
          ; zkapp_uri
          ; token_symbol
          ; timing
          ; voting_for
          }
          : Mina_base.Account_update.Update.t )
  | None, _ | _, None ->
      fail (Error.of_string "Could not get account from ledger")

let transaction_id_to_string id =
  Yojson.Basic.to_string (Graphql_lib.Scalars.TransactionId.serialize id)

(* if we expect failure, might want retry_on_graphql_error to be false *)
let send_online_payment ?(node_password = default_node_password) ~logger
    node_uri ~sender_pub_key ~receiver_pub_key ~amount ~fee =
  [%log info] "Sending a payment"
    ~metadata:
      [ ( "sender_pub_key"
        , Signature_lib.Public_key.Compressed.to_yojson sender_pub_key )
      ; ("node_uri", `String (Uri.to_string node_uri))
      ] ;
  let open Deferred.Or_error.Let_syntax in
  let sender_pk_str =
    Signature_lib.Public_key.Compressed.to_string sender_pub_key
  in
  [%log info] "send_payment: unlocking account"
    ~metadata:[ ("sender_pk", `String sender_pk_str) ] ;
  let unlock_sender_account_graphql () =
    let unlock_account_obj =
      Queries.Unlock_account.(
        make
        @@ makeVariables ~password:node_password ~public_key:sender_pub_key ())
    in
    exec_graphql_request ~logger ~node_uri ~initial_delay_sec:0.
      ~query_name:"unlock_sender_account_graphql" unlock_account_obj
  in
  let%bind _ = unlock_sender_account_graphql () in
  let send_payment_graphql () =
    let input =
      Mina_graphql.Types.Input.SendPaymentInput.make_input ~from:sender_pub_key
        ~to_:receiver_pub_key ~amount ~fee ()
    in
    let send_payment_obj =
      Queries.Send_payment.(make @@ makeVariables ~input ())
    in
    exec_graphql_request ~logger ~node_uri ~query_name:"send_payment_graphql"
      send_payment_obj
  in
  let%map sent_payment_obj = send_payment_graphql () in
  let return_obj = sent_payment_obj.sendPayment.payment in
  let res =
    Types.
      { id = transaction_id_to_string return_obj.id
      ; hash = return_obj.hash
      ; nonce = Mina_numbers.Account_nonce.of_int return_obj.nonce
      }
  in
  [%log info] "Sent payment"
    ~metadata:
      [ ("user_command_id", `String res.id)
      ; ("hash", `String (Transaction_hash.to_base58_check res.hash))
      ; ("nonce", `Int (Mina_numbers.Account_nonce.to_int res.nonce))
      ] ;
  res

let send_zkapp_batch ~logger node_uri
    ~(zkapp_commands : Mina_base.Zkapp_command.t list) =
  [%log info] "Sending zkapp transactions"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let open Deferred.Or_error.Let_syntax in
  let zkapp_commands_json =
    List.map zkapp_commands ~f:(fun zkapp_command ->
        Zkapp_command.read_all_proofs_from_disk zkapp_command
        |> Mina_base.Zkapp_command.to_json |> Yojson.Safe.to_basic )
    |> Array.of_list
  in
  let send_zkapp_graphql () =
    let send_zkapp_obj =
      Queries.Send_test_zkapp.(
        make @@ makeVariables ~zkapp_commands:zkapp_commands_json ())
    in
    exec_graphql_request ~logger ~node_uri ~query_name:"send_zkapp_graphql"
      send_zkapp_obj
  in
  let%bind sent_zkapp_obj = send_zkapp_graphql () in
  let%bind zkapp_ids =
    Deferred.Array.fold ~init:(Ok []) sent_zkapp_obj.internalSendZkapp
      ~f:(fun acc (zkapp_obj : Queries.Send_test_zkapp.t_internalSendZkapp) ->
        let%bind res =
          match zkapp_obj.zkapp.failureReason with
          | None ->
              let zkapp_id = transaction_id_to_string zkapp_obj.zkapp.id in
              [%log info] "Sent zkapp transaction"
                ~metadata:[ ("zkapp_id", `String zkapp_id) ] ;
              return zkapp_id
          | Some s ->
              Deferred.Or_error.errorf "Zkapp failed, reason: %s"
                ( Array.fold ~init:[] s ~f:(fun acc f ->
                      match f with
                      | None ->
                          acc
                      | Some f ->
                          let t =
                            ( Option.value_exn f.index
                            , f.failures |> Array.to_list |> List.rev )
                          in
                          t :: acc )
                |> Mina_base.Transaction_status.Failure.Collection.Display
                   .to_yojson |> Yojson.Safe.to_string )
        in
        let%map acc = Deferred.return acc in
        res :: acc )
  in
  return (List.rev zkapp_ids)

let get_pooled_zkapp_commands ~logger node_uri
    ~(pk : Signature_lib.Public_key.Compressed.t) =
  [%log info] "Retrieving zkapp_commands from transaction pool"
    ~metadata:
      [ ("node_uri", `String (Uri.to_string node_uri))
      ; ("pub_key", Signature_lib.Public_key.Compressed.to_yojson pk)
      ] ;
  let open Deferred.Or_error.Let_syntax in
  let get_pooled_zkapp_commands_graphql () =
    let get_pooled_zkapp_commands =
      Queries.Pooled_zkapp_commands.(
        make
        @@ makeVariables ~public_key:(Graphql_lib.Encoders.public_key pk) ())
    in
    exec_graphql_request ~logger ~node_uri
      ~query_name:"get_pooled_zkapp_commands" get_pooled_zkapp_commands
  in
  let%bind zkapp_pool_obj = get_pooled_zkapp_commands_graphql () in
  let transaction_ids =
    Array.map zkapp_pool_obj.pooledZkappCommands ~f:(fun zkapp_command ->
        zkapp_command.id |> Transaction_id.to_base64 )
    |> Array.to_list
  in
  [%log info] "Retrieved zkapp_commands from transaction pool"
    ~metadata:
      [ ("node_uri", `String (Uri.to_string node_uri))
      ; ( "transaction ids"
        , `List (List.map ~f:(fun t -> `String t) transaction_ids) )
      ] ;
  return transaction_ids

let send_delegation ?(node_password = default_node_password) ~logger node_uri
    ~sender_pub_key ~receiver_pub_key ~fee =
  [%log info] "Sending stake delegation"
    ~metadata:
      [ ( "sender_pub_key"
        , Signature_lib.Public_key.Compressed.to_yojson sender_pub_key )
      ; ("node_uri", `String (Uri.to_string node_uri))
      ] ;
  let open Deferred.Or_error.Let_syntax in
  let sender_pk_str =
    Signature_lib.Public_key.Compressed.to_string sender_pub_key
  in
  [%log info] "send_delegation: unlocking account"
    ~metadata:[ ("sender_pk", `String sender_pk_str) ] ;
  let unlock_sender_account_graphql () =
    let unlock_account_obj =
      Queries.Unlock_account.(
        make
        @@ makeVariables ~password:node_password ~public_key:sender_pub_key ())
    in
    exec_graphql_request ~logger ~node_uri
      ~query_name:"unlock_sender_account_graphql" unlock_account_obj
  in
  let%bind _ = unlock_sender_account_graphql () in
  let send_delegation_graphql () =
    let input =
      Mina_graphql.Types.Input.SendDelegationInput.make_input
        ~from:sender_pub_key ~to_:receiver_pub_key ~fee ()
    in
    let send_delegation_obj =
      Queries.Send_delegation.(make @@ makeVariables ~input ())
    in
    exec_graphql_request ~logger ~node_uri ~query_name:"send_delegation_graphql"
      send_delegation_obj
  in
  let%map result_obj = send_delegation_graphql () in
  let return_obj = result_obj.sendDelegation.delegation in
  let res =
    Types.
      { id = transaction_id_to_string return_obj.id
      ; hash = return_obj.hash
      ; nonce = Mina_numbers.Account_nonce.of_int return_obj.nonce
      }
  in
  [%log info] "stake delegation sent"
    ~metadata:
      [ ("user_command_id", `String res.id)
      ; ("hash", `String (Transaction_hash.to_base58_check res.hash))
      ; ("nonce", `Int (Mina_numbers.Account_nonce.to_int res.nonce))
      ] ;
  res

let send_payment_with_raw_sig_query ~sender_pub_key ~receiver_pub_key ~amount
    ~fee ~nonce ~memo ~(valid_until : Mina_numbers.Global_slot_since_genesis.t)
    ~raw_signature =
  let open Queries.Send_payment_with_raw_sig in
  let input =
    Mina_graphql.Types.Input.SendPaymentInput.make_input ~from:sender_pub_key
      ~to_:receiver_pub_key ~amount ~fee ~memo ~nonce
      ~valid_until:
        (Mina_numbers.Global_slot_since_genesis.to_uint32 valid_until)
      ()
  in
  make (makeVariables ~input ~rawSignature:raw_signature ())

let send_payment_with_raw_sig ~logger node_uri ~sender_pub_key ~receiver_pub_key
    ~amount ~fee ~nonce ~memo
    ~(valid_until : Mina_numbers.Global_slot_since_genesis.t) ~raw_signature =
  [%log info] "Sending a payment with raw signature"
    ~metadata:
      [ ( "sender_pub_key"
        , Signature_lib.Public_key.Compressed.to_yojson sender_pub_key )
      ; ("node_uri", `String (Uri.to_string node_uri))
      ] ;
  let open Deferred.Or_error.Let_syntax in
  let send_payment_graphql () =
    let send_payment_obj =
      send_payment_with_raw_sig_query ~sender_pub_key ~receiver_pub_key ~amount
        ~fee ~nonce ~memo ~valid_until ~raw_signature
    in
    [%log info]
      "send_payment_obj with $from $to $amount $fee $memo $nonce $valid_until \
       $raw_signature "
      ~metadata:
        [ ("from", Signature_lib.Public_key.Compressed.to_yojson sender_pub_key)
        ; ("to", Signature_lib.Public_key.Compressed.to_yojson receiver_pub_key)
        ; ("amount", Currency.Amount.to_yojson amount)
        ; ("fee", Currency.Fee.to_yojson fee)
        ; ("memo", `String memo)
        ; ("nonce", Account.Nonce.to_yojson nonce)
        ; ( "valid_until"
          , Mina_numbers.Global_slot_since_genesis.to_yojson valid_until )
        ; ("raw_signature", `String raw_signature)
        ] ;
    exec_graphql_request ~logger ~node_uri
      ~query_name:"Send_payment_with_raw_sig_graphql" send_payment_obj
  in
  let%map sent_payment_obj = send_payment_graphql () in
  let return_obj = sent_payment_obj.sendPayment.payment in
  let res =
    Types.
      { id = transaction_id_to_string return_obj.id
      ; hash = return_obj.hash
      ; nonce = Mina_numbers.Account_nonce.of_int return_obj.nonce
      }
  in
  [%log info] "Sent payment"
    ~metadata:
      [ ("user_command_id", `String res.id)
      ; ("hash", `String (Transaction_hash.to_base58_check res.hash))
      ; ("nonce", `Int (Mina_numbers.Account_nonce.to_int res.nonce))
      ] ;
  res

let sign_payment ~(sender_keypair : Signature_lib.Keypair.t) ~receiver_pub_key
    ~amount ~fee ~nonce ~memo ~valid_until ~signature_kind =
  let sender_pub_key =
    sender_keypair.public_key |> Signature_lib.Public_key.compress
  in
  let payload =
    let body =
      Signed_command_payload.Body.Payment
        { Payment_payload.Poly.receiver_pk = receiver_pub_key; amount }
    in
    let common =
      { Signed_command_payload.Common.Poly.fee
      ; fee_payer_pk = sender_pub_key
      ; nonce
      ; valid_until
      ; memo = Signed_command_memo.create_from_string_exn memo
      }
    in
    { Signed_command_payload.Poly.common; body }
  in
  Signed_command.sign_payload ~signature_kind sender_keypair.private_key payload
  |> Signature.Raw.encode

let sign_and_send_payment ~logger node_uri
    ~(sender_keypair : Signature_lib.Keypair.t) ~receiver_pub_key ~amount ~fee
    ~nonce ~memo ~valid_until ~signature_kind =
  let sender_pub_key =
    sender_keypair.public_key |> Signature_lib.Public_key.compress
  in
  let raw_signature =
    sign_payment ~sender_keypair ~receiver_pub_key ~amount ~fee ~nonce ~memo
      ~valid_until ~signature_kind
  in
  send_payment_with_raw_sig ~logger node_uri ~sender_pub_key ~receiver_pub_key
    ~amount ~fee ~nonce ~memo ~valid_until ~raw_signature

let send_test_payments ~(repeat_count : Unsigned.UInt32.t)
    ~(repeat_delay_ms : Unsigned.UInt32.t) ~logger node_uri
    ~(senders : Signature_lib.Private_key.t list)
    ~(receiver_pub_key : Account.key) ~amount ~fee =
  [%log info] "Sending a series of test payments"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let open Deferred.Or_error.Let_syntax in
  let send_payment_graphql () =
    let send_payment_obj =
      Queries.Send_test_payments.(
        make
        @@ makeVariables ~senders ~receiver:receiver_pub_key
             ~amount:(Currency.Amount.to_uint64 amount)
             ~fee:(Currency.Fee.to_uint64 fee)
             ~repeat_count ~repeat_delay_ms ())
    in
    exec_graphql_request ~logger ~node_uri ~query_name:"send_payment_graphql"
      send_payment_obj
  in
  let%map _ = send_payment_graphql () in
  [%log info] "Sent test payments"

let set_snark_worker ~logger node_uri ~new_snark_pub_key =
  [%log info] "Changing snark worker key"
    ~metadata:
      [ ( "new_snark_pub_key"
        , Signature_lib.Public_key.Compressed.to_yojson new_snark_pub_key )
      ; ("node_uri", `String (Uri.to_string node_uri))
      ] ;
  let open Deferred.Or_error.Let_syntax in
  let set_snark_worker_graphql () =
    let input = Some new_snark_pub_key in
    let set_snark_worker_obj =
      Queries.Set_snark_worker.(make @@ makeVariables ~input ())
    in
    exec_graphql_request ~logger ~node_uri
      ~query_name:"set_snark_worker_graphql" set_snark_worker_obj
  in
  let%map result_obj = set_snark_worker_graphql () in
  let returned_last_snark_worker_opt =
    result_obj.setSnarkWorker.lastSnarkWorker
  in
  let last_snark_worker =
    match returned_last_snark_worker_opt with
    | None ->
        "<no last snark worker>"
    | Some last ->
        last |> Account.Key.to_yojson |> Yojson.Safe.to_string
  in
  [%log info] "snark worker changed, lastSnarkWorker: %s" last_snark_worker
    ~metadata:[ ("lastSnarkWorker", `String last_snark_worker) ] ;
  ()

let set_snark_work_fee ~logger node_uri ~new_snark_work_fee =
  [%log info] "Changing snark work fee"
    ~metadata:
      [ ("new_snark_work_fee", `Int new_snark_work_fee)
      ; ("node_uri", `String (Uri.to_string node_uri))
      ] ;
  let open Deferred.Or_error.Let_syntax in
  let set_snark_work_fee_graphql () =
    let set_snark_work_fee_obj =
      Queries.Set_snark_work_fee.(
        make
        @@ makeVariables ~fee:(Unsigned.UInt64.of_int new_snark_work_fee) ())
    in
    exec_graphql_request ~logger ~node_uri
      ~query_name:"set_snark_work_fee_graphql" set_snark_work_fee_obj
  in
  let%map result_obj = set_snark_work_fee_graphql () in
  let last_snark_work_fee =
    Currency.Fee.to_string result_obj.setSnarkWorkFee.lastFee
  in
  [%log info] "snark work fee changed, lastSnarkWorkFee: %s" last_snark_work_fee
    ~metadata:
      [ ("lastSnarkWorkFee", `String last_snark_work_fee)
      ; ("node_uri", `String (Uri.to_string node_uri))
      ] ;
  ()

let get_metrics ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  [%log info] "Getting node's metrics"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let query_obj = Queries.Query_metrics.make () in
  let%bind query_result_obj =
    exec_graphql_request ~logger ~node_uri ~query_name:"query_metrics" query_obj
  in
  [%log info] "get_metrics, finished exec_graphql_request" ;
  let block_production_delay =
    Array.to_list @@ query_result_obj.daemonStatus.metrics.blockProductionDelay
  in
  let metrics = query_result_obj.daemonStatus.metrics in
  let transaction_pool_diff_received = metrics.transactionPoolDiffReceived in
  let transaction_pool_diff_broadcasted =
    metrics.transactionPoolDiffBroadcasted
  in
  let transactions_added_to_pool = metrics.transactionsAddedToPool in
  let transaction_pool_size = metrics.transactionPoolSize in
  [%log info]
    "get_metrics, result of graphql query (block_production_delay; \
     tx_received; tx_broadcasted; txs_added_to_pool; tx_pool_size) (%s; %d; \
     %d; %d; %d)"
    (String.concat ~sep:", " @@ List.map ~f:string_of_int block_production_delay)
    transaction_pool_diff_received transaction_pool_diff_broadcasted
    transactions_added_to_pool transaction_pool_size ;
  return
    Types.
      { block_production_delay
      ; transaction_pool_diff_broadcasted
      ; transaction_pool_diff_received
      ; transactions_added_to_pool
      ; transaction_pool_size
      }

let get_transaction_pool_status ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  let query_obj = Queries.Query_transaction_pool_status.make () in
  let%bind query_result_obj =
    exec_graphql_request ~logger ~node_uri
      ~query_name:"query_transaction_pool_status" query_obj
  in
  let status = query_result_obj.transactionPoolStatus in
  let%map minimum_fee_per_weight_unit =
    Option.value_map status.minimumFeePerWeightUnit ~default:(return None)
      ~f:(fun fee_rate ->
        Deferred.return
          (let open Or_error.Let_syntax in
          let%bind q = Or_error.try_with (fun () -> Q.of_string fee_rate) in
          Currency.Fee_rate.of_q q
          |> Result.of_option
               ~error:
                 (Error.createf "Invalid minimumFeePerWeightUnit %s" fee_rate)
          >>| Option.some) )
  in
  Types.
    { size = status.size
    ; max_size = status.maxSize
    ; minimum_fee_per_weight_unit
    }

let start_filtered_log node_uri ~logger ~log_filter ~retry_delay_sec =
  let open Deferred.Let_syntax in
  let query_obj =
    Queries.StartFilteredLog.(make @@ makeVariables ~filter:log_filter ())
  in
  let%bind res =
    exec_graphql_request ~logger:(Logger.null ()) ~retry_delay_sec ~node_uri
      ~query_name:"StartFilteredLog" query_obj
  in
  match res with
  | Ok query_result_obj ->
      let had_already_started = query_result_obj.startFilteredLog in
      if had_already_started then return (Ok ())
      else (
        [%log error]
          "Attempted to start structured log collection on $node, but it had \
           already started"
          ~metadata:[ ("node", `String (Uri.to_string node_uri)) ] ;
        (* TODO: If this is common, figure out what to do *)
        return (Ok ()) )
  | Error e ->
      return (Error e)

let get_filtered_log_entries ~last_log_index_seen node_uri =
  let open Deferred.Or_error.Let_syntax in
  let query_obj =
    Queries.GetFilteredLogEntries.(
      make @@ makeVariables ~offset:last_log_index_seen ())
  in
  let%bind query_result_obj =
    exec_graphql_request ~logger:(Logger.null ()) ~num_tries:1 ~node_uri
      ~query_name:"GetFilteredLogEntries" query_obj
  in
  let res = query_result_obj.getFilteredLogEntries in
  if res.isCapturing then
    return (query_result_obj.daemonStatus.uptimeSecs, res.logMessages)
  else
    Deferred.Or_error.error_string
      "Node is not currently capturing structured log messages"

(** Whether nothing is listening on [node_uri]'s port, i.e. the daemon is not
    running, as opposed to running but slow to answer. *)
let refuses_connections node_uri =
  let where_to_connect =
    Tcp.Where_to_connect.of_host_and_port
      (Host_and_port.create
         ~host:(Option.value (Uri.host node_uri) ~default:"127.0.0.1")
         ~port:(Option.value (Uri.port node_uri) ~default:80) )
  in
  match%map
    Monitor.try_with ~here:[%here] (fun () ->
        Tcp.with_connection where_to_connect (fun _ _ _ -> Deferred.unit) )
  with
  | Ok () ->
      false
  | Error exn -> (
      match Monitor.extract_exn exn with
      | Core_unix.Unix_error (Core_unix.ECONNREFUSED, _, _) ->
          true
      | _ ->
          false )

(** Poll [node_uri] for its filtered log entries every [poll_interval_sec].

    [on_error] is called when the daemon is not running (it refuses
    connections), when it has answered nothing for [offline_after_sec], and
    when it has restarted since the last poll; polling then continues from the
    start of the restarted daemon's log. *)
let poll_filtered_log_entries ?(initial_delay_sec = 0.) ~poll_interval_sec
    ?(offline_after_sec = 30.) ?timeout_sec ~on_entries ~on_error node_uri =
  let open Deferred.Let_syntax in
  let%bind () = after (Time.Span.of_sec initial_delay_sec) in
  let deadline =
    Option.map timeout_sec ~f:(fun t ->
        Time.add (Time.now ()) (Time.Span.of_sec t) )
  in
  let rec loop ~last_log_index_seen ~last_uptime_secs ~last_answered =
    let report e ~last_log_index_seen ~last_uptime_secs =
      match%bind on_error e with
      | `Continue ->
          loop ~last_log_index_seen ~last_uptime_secs
            ~last_answered:(Time.now ())
      | `Stop ->
          Deferred.Or_error.ok_unit
    in
    match deadline with
    | Some d when Time.( >= ) (Time.now ()) d ->
        Deferred.Or_error.error_string
          "Timed out polling for filtered log entries"
    | _ -> (
        let%bind () = after (Time.Span.of_sec poll_interval_sec) in
        let%bind result =
          get_filtered_log_entries ~last_log_index_seen node_uri
        in
        match result with
        | Ok (uptime_secs, _)
          when Option.exists last_uptime_secs ~f:(fun last ->
                   uptime_secs < last ) ->
            report
              (Error.createf
                 "Daemon restarted between polls (uptime went from %d to %ds)"
                 (Option.value_exn last_uptime_secs)
                 uptime_secs )
              ~last_log_index_seen:0 ~last_uptime_secs:(Some uptime_secs)
        | Ok (uptime_secs, entries) -> (
            let last_log_index_seen =
              Array.length entries + last_log_index_seen
            in
            match%bind on_entries entries with
            | `Continue ->
                loop ~last_log_index_seen ~last_uptime_secs:(Some uptime_secs)
                  ~last_answered:(Time.now ())
            | `Stop ->
                Deferred.Or_error.ok_unit )
        | Error e ->
            let%bind refused = refuses_connections node_uri in
            if
              refused
              || Time.Span.( >= )
                   (Time.diff (Time.now ()) last_answered)
                   (Time.Span.of_sec offline_after_sec)
            then report e ~last_log_index_seen ~last_uptime_secs
            else loop ~last_log_index_seen ~last_uptime_secs ~last_answered )
  in
  loop ~last_log_index_seen:0 ~last_uptime_secs:None
    ~last_answered:(Time.now ())

let get_detailed_best_chain ?max_length ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  let query_obj =
    Queries.Best_chain_for_slot_end_test.(make @@ makeVariables ?max_length ())
  in
  let%bind result =
    exec_graphql_request ~logger ~retry_delay_sec:10.0 ~node_uri
      ~query_name:"GetBlockSlot" query_obj
  in
  match result.bestChain with
  | None | Some [||] ->
      Deferred.Or_error.error_string "failed to get best chains"
  | Some chain ->
      return
      @@ List.map (Array.to_list chain) ~f:(fun block ->
             Types.
               { state_hash = block.stateHash
               ; command_transaction_count = block.commandTransactionCount
               ; coinbase = block.transactions.coinbase
               ; snark_work_count = block.snarkJobs |> Array.length
               ; slot = block.protocolState.consensusState.slot
               ; slot_since_genesis =
                   block.protocolState.consensusState.slotSinceGenesis
               } )

(** Convert the graphql_ppx sync status variant to [Sync_status.t]. *)
let parse_sync_status = function
  | `SYNCED ->
      `Synced
  | `BOOTSTRAP ->
      `Bootstrap
  | `CATCHUP ->
      `Catchup
  | `CONNECTING ->
      `Connecting
  | `LISTENING ->
      `Listening
  | `OFFLINE ->
      `Offline

(** Get the node's sync status. *)
let get_sync_status ?num_tries ?retry_delay_sec ?deadline ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  [%log info] "Getting sync status"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let query_obj = Queries.Sync_status.(make @@ makeVariables ()) in
  let%map result =
    exec_graphql_request ?num_tries ?retry_delay_sec ?deadline ~logger ~node_uri
      ~query_name:"sync_status" query_obj
  in
  parse_sync_status result.syncStatus

(** Get comprehensive daemon status including sync state, chain heights,
    uptime, commit, and connected peers. *)
let get_daemon_status ?num_tries ?retry_delay_sec ?deadline ~logger node_uri =
  let open Deferred.Or_error.Let_syntax in
  [%log info] "Getting daemon status"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let query_obj = Queries.Daemon_status.(make @@ makeVariables ()) in
  let%map result =
    exec_graphql_request ?num_tries ?retry_delay_sec ?deadline ~logger ~node_uri
      ~query_name:"daemon_status" query_obj
  in
  let ds = result.daemonStatus in
  let peers =
    ds.peers |> Array.to_list
    |> List.map ~f:(fun (p : Queries.Daemon_status.t_daemonStatus_peers) ->
           { Types.peer_id = p.peerId; host = p.host; port = p.libp2pPort } )
  in
  Types.
    { sync_status = parse_sync_status ds.syncStatus
    ; blockchain_length = ds.blockchainLength
    ; highest_block_length_received = Some ds.highestBlockLengthReceived
    ; uptime_secs = Some ds.uptimeSecs
    ; state_hash = ds.stateHash
    ; commit_id = Some ds.commitId
    ; peer_count = List.length peers
    ; peers
    }

(** Get what the node is doing to reach the network's chain. *)
let get_bootstrap_status ?num_tries ?retry_delay_sec ?deadline ~logger node_uri
    =
  let open Deferred.Or_error.Let_syntax in
  [%log info] "Getting bootstrap status"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let query_obj = Queries.Bootstrap_status.(make @@ makeVariables ()) in
  let%map result =
    exec_graphql_request ?num_tries ?retry_delay_sec ?deadline ~logger ~node_uri
      ~query_name:"bootstrap_status" query_obj
  in
  let bs = result.bootstrapStatus in
  let phase : Bootstrap_status.Phase.t =
    match bs.phase with
    | `STARTING ->
        Starting
    | `WAITING_FOR_GENESIS ->
        Waiting_for_genesis
    | `WAITING_FOR_PEERS ->
        Waiting_for_peers
    | `FETCHING_BEST_TIP ->
        Fetching_best_tip
    | `SYNCING_ROOT_LEDGER ->
        Syncing_root_ledger
    | `DOWNLOADING_SCAN_STATE ->
        Downloading_scan_state
    | `BUILDING_STAGED_LEDGER ->
        Building_staged_ledger
    | `SYNCING_EPOCH_LEDGERS ->
        Syncing_epoch_ledgers
    | `LOADING_FRONTIER ->
        Loading_frontier
    | `PARTICIPATING ->
        Participating
  in
  let ledger_syncs =
    bs.ledgerSyncs |> Array.to_list
    |> List.map
         ~f:(fun (s : Queries.Bootstrap_status.t_bootstrapStatus_ledgerSyncs) ->
           let ledger : Bootstrap_status.Ledger.t =
             match s.ledger with
             | `ROOT_SNARKED ->
                 Root_snarked
             | `STAKING_EPOCH ->
                 Staking_epoch
             | `NEXT_EPOCH ->
                 Next_epoch
           in
           let p = s.progress in
           { Bootstrap_status.Snapshot.ledger
           ; target = s.target
           ; active = s.active
           ; progress =
               { targets = p.targets
               ; target_set_at = p.targetSetAt
               ; pending_child_hashes = p.pendingChildHashes
               ; pending_contents = p.pendingContents
               ; synced = p.synced
               ; answers_accepted = p.answersAccepted
               ; answers_ignored = p.answersIgnored
               ; answers_rejected = p.answersRejected
               ; last_accepted_answer_at = p.lastAcceptedAnswerAt
               ; num_accounts = p.numAccounts
               ; accounts_settled = p.accountsSettled
               ; accounts_received = p.accountsReceived
               }
           } )
  in
  { Bootstrap_status.Snapshot.phase
  ; phase_started_at = bs.phaseStartedAt
  ; bootstrap_started_at = bs.bootstrapStartedAt
  ; bootstrap_attempts = bs.bootstrapAttempts
  ; last_attempt_failure = bs.lastAttemptFailure
  ; ledger_syncs
  }

(** Check readiness: synced, peer count above threshold, chain caught up. *)
let get_readiness ?num_tries ?retry_delay_sec ?deadline ~logger node_uri
    ~min_peers =
  let open Deferred.Or_error.Let_syntax in
  [%log info] "Checking readiness"
    ~metadata:[ ("node_uri", `String (Uri.to_string node_uri)) ] ;
  let query_obj = Queries.Daemon_readiness.(make @@ makeVariables ()) in
  let%map result =
    exec_graphql_request ?num_tries ?retry_delay_sec ?deadline ~logger ~node_uri
      ~query_name:"daemon_readiness" query_obj
  in
  let ds = result.daemonStatus in
  let sync_status = parse_sync_status ds.syncStatus in
  let peer_count = Array.length ds.peers in
  let is_synced = Sync_status.equal sync_status `Synced in
  let has_peers = peer_count >= min_peers in
  let chain_ok =
    match ds.blockchainLength with
    | Some cl ->
        cl = ds.highestBlockLengthReceived
    | None ->
        false
  in
  Types.
    { ready = is_synced && has_peers && chain_ok
    ; sync_status
    ; peer_count
    ; blockchain_length = ds.blockchainLength
    ; highest_block_length_received = Some ds.highestBlockLengthReceived
    }
