open Async
open Core
open Mina_base
open Mina_transaction
open Pipe_lib
open Signature_lib

let%test_module "Archive node unit tests" =
  ( module struct
    let logger = Logger.create ()

    let proof_level = Genesis_constants.Proof_level.No_check

    let precomputed_values =
      { (Lazy.force Precomputed_values.for_unit_tests) with proof_level }

    let constraint_constants = precomputed_values.constraint_constants

    let genesis_constants = precomputed_values.genesis_constants

    let verifier =
      Async.Thread_safe.block_on_async_exn (fun () ->
          Verifier.For_tests.default ~constraint_constants ~logger ~proof_level
            () )

    module Genesis_ledger = (val Genesis_ledger.for_unit_tests)

    let archive_uri =
      match Sys.getenv "MINA_TEST_POSTGRES" with
      | Some uri ->
          Uri.of_string uri
      | None ->
          failwith
            "MINA_TEST_POSTGRES is not set: the archive tests need a \
             PostgreSQL database with the archive schema (CI sets it up with \
             buildkite/scripts/setup-database-for-archive-node.sh)"

    let conn_lazy =
      lazy
        ( Thread_safe.block_on_async_exn
        @@ fun () ->
        match%bind Mina_caqti.connect archive_uri with
        | Ok conn ->
            return conn
        | Error e ->
            failwith @@ Caqti_error.show e )

    let conn_pool_lazy =
      lazy
        ( match Mina_caqti.connect_pool archive_uri with
        | Ok pool ->
            pool
        | Error e ->
            failwith @@ Caqti_error.show e )

    let keys = Array.init 5 ~f:(fun _ -> Keypair.create ())

    let user_command_signed_gen =
      Mina_generators.User_command_generators.payment_with_random_participants
        ~keys ~max_amount:1000 ~fee_range:10 ()

    let genesis_state_view =
      let genesis_state_body =
        precomputed_values.protocol_state_with_hashes.data.body
      in
      Mina_state.Protocol_state.Body.view genesis_state_body

    let user_command_zkapp_gen :
        ('a, Zkapp_command.t) User_command.t_ Base_quickcheck.Generator.t =
      let open Base_quickcheck.Generator.Let_syntax in
      let%bind initial_balance =
        Base_quickcheck.Generator.int64_uniform_inclusive 200_000_000_000_000L
          400_000_000_000_000L
        >>| Unsigned.UInt64.of_int64 >>| Currency.Balance.of_uint64
      and fee_payer_key_index =
        Base_quickcheck.Generator.int_inclusive 0 @@ (Array.length keys - 1)
      in
      let test_keys = Array.init 10 ~f:(fun _ -> Keypair.create ()) in
      let extra_keys = Array.init 10 ~f:(fun _ -> Keypair.create ()) in
      let keys = Array.append test_keys extra_keys in
      let fee_payer_keypair = keys.(fee_payer_key_index) in
      let keymap =
        Array.map keys ~f:(fun { public_key; private_key } ->
            (Public_key.compress public_key, private_key) )
        |> Array.to_list |> Public_key.Compressed.Map.of_alist_exn
      in
      let ledger = Mina_ledger.Ledger.create ~depth:10 () in
      let public_keys =
        Array.map test_keys ~f:(fun key -> Public_key.compress key.public_key)
      in
      let account_ids =
        Array.map public_keys ~f:(fun pk ->
            Account_id.create pk Token_id.default )
      in
      let zkappify_account (account : Account.t) : Account.t =
        let verification_key =
          Some
            With_hash.
              { data = Side_loaded_verification_key.dummy
              ; hash = Zkapp_account.dummy_vk_hash ()
              }
        in
        let zkapp = Some { Zkapp_account.default with verification_key } in
        { account with zkapp }
      in
      let accounts =
        Array.mapi account_ids ~f:(fun ndx account_id ->
            let account = Account.create account_id initial_balance in
            if ndx mod 2 = 0 then (account_id, account)
            else (account_id, zkappify_account account) )
      in
      Array.map accounts ~f:(fun (account_id, account) ->
          Mina_ledger.Ledger.get_or_create_account ledger account_id account
          |> Or_error.ok_exn )
      |> fun _ ->
      let%map (zkapp_command : Zkapp_command.t) =
        Mina_generators.Zkapp_command_generators.gen_zkapp_command_from
          ~fee_payer_keypair ~keymap ~ledger
          ~protocol_state_view:genesis_state_view ~constraint_constants
          ~genesis_constants ()
      in
      User_command.Zkapp_command zkapp_command

    let fee_transfer_gen =
      Fee_transfer.Single.Gen.with_random_receivers ~min_fee:0 ~max_fee:10
        ~token:(Quickcheck.Generator.return Token_id.default)
        keys

    let coinbase_gen =
      Coinbase.Gen.with_random_receivers ~keys ~min_amount:20 ~max_amount:100
        ~fee_transfer:(fun ~coinbase_amount ->
          Coinbase.Fee_transfer.Gen.with_random_receivers ~keys
            ~min_fee:Currency.Fee.zero coinbase_amount )

    let proof_cache_db = Proof_cache_tag.For_tests.create_db ()

    let%test_unit "User_command: read and write signed command" =
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      Async.Quickcheck.async_test ~sexp_of:[%sexp_of: User_command.t]
        user_command_signed_gen ~f:(fun user_command ->
          let transaction_hash =
            Transaction_hash.hash_command_with_hashes user_command
          in
          match%map
            let open Deferred.Result.Let_syntax in
            let%bind user_command_id =
              Processor.User_command.add_if_doesn't_exist conn ~logger
                ~transaction_hash ~v1_transaction_hash:false user_command
            in
            let%map result =
              Processor.User_command.find conn ~transaction_hash
                ~v1_transaction_hash:false
              >>| function
              | Some (`Signed_command_id signed_command_id) ->
                  Some signed_command_id
              | Some (`Zkapp_command_id _) | None ->
                  None
            in
            [%test_result: int] ~expect:user_command_id
              (Option.value_exn result)
          with
          | Ok () ->
              ()
          | Error e ->
              failwith @@ Caqti_error.show e )

    let%test_unit "User_command: read and write zkapp command" =
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      Async.Quickcheck.async_test ~trials:20 ~sexp_of:[%sexp_of: User_command.t]
        user_command_zkapp_gen ~f:(fun user_command ->
          let transaction_hash =
            Transaction_hash.hash_command_with_hashes user_command
          in
          match user_command with
          | Signed_command _ ->
              failwith "zkapp_gen failed"
          | Zkapp_command p -> (
              let rec add_token_owners
                  (forest :
                    ( Account_update.t
                    , Zkapp_command.Digest.Account_update.t
                    , Zkapp_command.Digest.Forest.t )
                    Zkapp_command.Call_forest.t ) =
                List.iter forest ~f:(fun { With_stack_hash.elt = tree; _ } ->
                    if List.is_empty tree.calls then ()
                    else
                      let acct_id =
                        Account_update.account_id tree.account_update
                      in
                      let token_id =
                        Account_id.derive_token_id ~owner:acct_id
                      in
                      Processor.Token_owners.add_to_owner_tbl token_id acct_id ;
                      add_token_owners tree.calls )
              in
              let%bind _ =
                Processor.Protocol_versions.add_if_doesn't_exist conn
                  ~transaction:Protocol_version.(transaction current)
                  ~network:Protocol_version.(network current)
                  ~patch:Protocol_version.(patch current)
              in
              add_token_owners p.account_updates ;
              match%map
                let open Deferred.Result.Let_syntax in
                let%bind user_command_id =
                  Processor.User_command.add_if_doesn't_exist conn ~logger
                    ~transaction_hash ~v1_transaction_hash:false user_command
                in
                let%map result =
                  Processor.User_command.find conn ~transaction_hash
                    ~v1_transaction_hash:false
                  >>| function
                  | Some (`Zkapp_command_id zkapp_command_id) ->
                      Some zkapp_command_id
                  | Some (`Signed_command_id _) | None ->
                      None
                in
                [%test_result: int] ~expect:user_command_id
                  (Option.value_exn result)
              with
              | Ok () ->
                  ()
              | Error e ->
                  failwith @@ Caqti_error.show e ) )

    let%test_unit "Zkapp_command: duplicate insertion returns same id" =
      (* Regression test for issue 19041: calls add_inner twice on the same
         connection to simulate the concurrent race where two transactions both
         pass find_opt (hash not yet present) and reach the inner upsert.  The
         first call inserts; the second call hits ON CONFLICT (hash) and returns
         the same id instead of UNIQUE-violating. *)
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      Async.Quickcheck.async_test ~trials:20 ~sexp_of:[%sexp_of: User_command.t]
        user_command_zkapp_gen ~f:(fun user_command ->
          match user_command with
          | Signed_command _ ->
              failwith "zkapp_gen failed"
          | Zkapp_command p -> (
              let rec add_token_owners
                  (forest :
                    ( Account_update.t
                    , Zkapp_command.Digest.Account_update.t
                    , Zkapp_command.Digest.Forest.t )
                    Zkapp_command.Call_forest.t ) =
                List.iter forest ~f:(fun { With_stack_hash.elt = tree; _ } ->
                    if List.is_empty tree.calls then ()
                    else
                      let acct_id =
                        Account_update.account_id tree.account_update
                      in
                      let token_id =
                        Account_id.derive_token_id ~owner:acct_id
                      in
                      Processor.Token_owners.add_to_owner_tbl token_id acct_id ;
                      add_token_owners tree.calls )
              in
              let%bind _ =
                Processor.Protocol_versions.add_if_doesn't_exist conn
                  ~transaction:Protocol_version.(transaction current)
                  ~network:Protocol_version.(network current)
                  ~patch:Protocol_version.(patch current)
              in
              add_token_owners p.account_updates ;
              match%map
                let open Deferred.Result.Let_syntax in
                let%bind id1 =
                  Processor.For_test.add_zkapp_command_without_find_opt ~logger
                    conn p
                    ~transaction_hash:
                      (Transaction_hash.hash_zkapp_command_with_hashes p)
                in
                let%map id2 =
                  Processor.For_test.add_zkapp_command_without_find_opt ~logger
                    conn p
                    ~transaction_hash:
                      (Transaction_hash.hash_zkapp_command_with_hashes p)
                in
                [%test_result: int] ~expect:id1 id2
              with
              | Ok () ->
                  ()
              | Error e ->
                  failwith @@ Caqti_error.show e ) )

    let%test_unit "Fee_transfer: read and write" =
      let kind_gen =
        let open Quickcheck.Generator in
        let open Quickcheck.Generator.Let_syntax in
        let%map b = bool in
        if b then `Normal else `Via_coinbase
      in
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      Async.Quickcheck.async_test
        ~sexp_of:[%sexp_of: [ `Normal | `Via_coinbase ] * Fee_transfer.Single.t]
        (Quickcheck.Generator.tuple2 kind_gen fee_transfer_gen)
        ~f:(fun (kind, fee_transfer) ->
          let transaction_hash =
            Transaction_hash.hash_fee_transfer fee_transfer
          in
          match%map
            let open Deferred.Result.Let_syntax in
            let%bind fee_transfer_id =
              Processor.Fee_transfer.add_if_doesn't_exist conn fee_transfer kind
                ~transaction_hash
            in
            let%map result =
              Processor.Internal_command.find_opt conn ~transaction_hash
                ~v1_transaction_hash:false
                ~command_type:(Processor.Fee_transfer.Kind.to_string kind)
            in
            [%test_result: int] ~expect:fee_transfer_id
              (Option.value_exn result)
          with
          | Ok () ->
              ()
          | Error e ->
              failwith @@ Caqti_error.show e )

    let%test_unit "Coinbase: read and write" =
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      Async.Quickcheck.async_test ~sexp_of:[%sexp_of: Coinbase.t] coinbase_gen
        ~f:(fun coinbase ->
          let transaction_hash = Transaction_hash.hash_coinbase coinbase in
          match%map
            let open Deferred.Result.Let_syntax in
            let%bind coinbase_id =
              Processor.Coinbase.add_if_doesn't_exist conn coinbase
                ~transaction_hash
            in
            let%map result =
              Processor.Internal_command.find_opt conn ~transaction_hash
                ~v1_transaction_hash:false
                ~command_type:Processor.Coinbase.coinbase_command_type
            in
            [%test_result: int] ~expect:coinbase_id (Option.value_exn result)
          with
          | Ok () ->
              ()
          | Error e ->
              failwith @@ Caqti_error.show e )

    let%test_unit "Block: read and write" =
      let pool = Lazy.force conn_pool_lazy in
      Quickcheck.test ~trials:20
        ( Quickcheck.Generator.with_size ~size:10
        @@ Quickcheck_lib.gen_imperative_list
             (Transition_frontier.For_tests.gen_genesis_breadcrumb
                ~precomputed_values ~verifier () )
             (Transition_frontier.Breadcrumb.For_tests.gen_non_deferred
                ?logger:None ~precomputed_values ~verifier ?trust_system:None
                ~accounts_with_secret_keys:(Lazy.force Genesis_ledger.accounts)
                () ) )
        ~f:(fun breadcrumbs ->
          Thread_safe.block_on_async_exn
          @@ fun () ->
          let reader, writer =
            Strict_pipe.create ~name:"archive"
              (Buffered (`Capacity 100, `Overflow Crash))
          in
          let diffs =
            List.map
              ~f:(fun breadcrumb ->
                Diff.Transition_frontier
                  (Diff.Builder.breadcrumb_added ~precomputed_values ~logger
                     breadcrumb ) )
              breadcrumbs
          in
          List.iter diffs ~f:(Strict_pipe.Writer.write writer) ;
          Strict_pipe.Writer.close writer ;
          let%bind () =
            Processor.run ~proof_cache_db
              ~genesis_constants:precomputed_values.genesis_constants
              ~constraint_constants:precomputed_values.constraint_constants pool
              reader ~logger ~delete_older_than:None
          in
          match%map
            Mina_caqti.deferred_result_list_fold breadcrumbs ~init:()
              ~f:(fun () breadcrumb ->
                Mina_caqti.Pool.use
                  (fun conn ->
                    let open Deferred.Result.Let_syntax in
                    match%bind
                      Processor.Block.find_opt conn
                        ~state_hash:
                          (Transition_frontier.Breadcrumb.state_hash breadcrumb)
                    with
                    | Some id ->
                        let%bind Processor.Block.{ parent_id; _ } =
                          Processor.Block.load conn ~id
                        in
                        if
                          Unsigned.UInt32.compare
                            ( Consensus.Data.Consensus_state.blockchain_length
                            @@ Transition_frontier.Breadcrumb.consensus_state
                                 breadcrumb )
                            (Unsigned.UInt32.of_int 1)
                          > 0
                        then
                          Processor.For_test.assert_parent_exist ~parent_id
                            ~parent_hash:
                              (Transition_frontier.Breadcrumb.parent_hash
                                 breadcrumb )
                            conn
                        else Deferred.Result.return ()
                    | None ->
                        failwith "Failed to find saved block in database" )
                  pool )
          with
          | Ok () ->
              ()
          | Error e ->
              failwith @@ Caqti_error.show e )

    (* A token symbol (at most 6 bytes) and a zkApp URI are any bytes on chain,
       not necessarily UTF-8. Each value can break a different layer: invalid
       UTF-8 (lone 0xff, a cut multi-byte sequence), NUL (text cannot hold it;
       a C-string parameter is cut there), text that bytea's own input syntax
       would decode (backslash-x, quotes), and valid multi-byte UTF-8. *)
    let any_byte_token_symbols =
      [ ""
      ; "MINA"
      ; "\xff"
      ; "a\xc3"
      ; "\x00"
      ; "a\x00b"
      ; "\x00\xfe"
      ; "\\x41"
      ; "'\"\\"
      ; "\xc3\xa9"
      ; "\xf0\x9f\xa6\x8a"
      ; "\x80\x9f\xc0\xf5\xfe\xff"
      ]

    let any_byte_round_trip ~what ~values ~add ~load conn =
      Deferred.List.iter values ~how:`Sequential ~f:(fun value ->
          let ctx = sprintf "%s %S" what value in
          let%bind id = add conn value >>| Mina_caqti.ok_exn ~ctx in
          let%bind id_again = add conn value >>| Mina_caqti.ok_exn ~ctx in
          [%test_eq: int] ~message:(ctx ^ ": stored once") id id_again ;
          let%map loaded = load conn id >>| Mina_caqti.ok_exn ~ctx in
          [%test_eq: string] ~message:(ctx ^ ": read back exactly") value loaded )

    let%test_unit "Token_symbols, Zkapp_uri: any bytes round trip" =
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      let%bind () =
        any_byte_round_trip ~what:"token symbol" ~values:any_byte_token_symbols
          ~add:Processor.Token_symbols.add_if_doesn't_exist
          ~load:Processor.Token_symbols.load conn
      in
      (* a zkApp URI is at most 255 bytes: 0x00..0xfe at once (0xff is above) *)
      any_byte_round_trip ~what:"zkApp URI"
        ~values:(any_byte_token_symbols @ [ String.init 255 ~f:Char.of_int_exn ])
        ~add:Processor.Zkapp_uri.add_if_doesn't_exist
        ~load:Processor.Zkapp_uri.load conn

    let ok_exn result = Mina_caqti.ok_exn result

    (* [zkapp_states] had no UNIQUE constraint, and its content dedup was a
       SELECT and then an INSERT, which is not atomic: two writers could both
       find no row and both insert. After that, each lookup of that content
       failed with "Received 2 tuples, expected at most one"; that broke
       [mina-archive-hardfork-toolbox populate-genesis-accounts]. Now
       [zkapp_states_elements_key] rejects the second row, and the archive
       inserts with ON CONFLICT DO NOTHING. *)
    let%test_unit "Zkapp_states: the same content is stored once, a duplicate \
                   row is rejected" =
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      (* Any app state is good: the assertions hold if the row is there from an
         earlier run or not. *)
      let app_state = Zkapp_account.default.app_state in
      let%bind id =
        Processor.Zkapp_states.add_if_doesn't_exist conn app_state >>| ok_exn
      in
      let%bind id_again =
        Processor.Zkapp_states.add_if_doesn't_exist conn app_state >>| ok_exn
      in
      [%test_eq: int] ~message:"stored once" id id_again ;
      (* A plain INSERT of the same content, as the archive did after a lookup
         that found no row. *)
      let%bind row = Processor.Zkapp_states.load conn id >>| ok_exn in
      let plain_insert =
        Mina_caqti.insert_into_cols_returning ~returning:("id", Caqti_type.int)
          ~table_name:Processor.Zkapp_states.table_name
          ~cols:(Processor.Zkapp_states.names, Processor.Zkapp_states.typ)
          ()
      in
      match%map plain_insert.run conn row with
      | Ok _ ->
          failwith
            "a duplicate zkapp_states row was accepted: \
             zkapp_states_elements_key is missing"
      | Error _ ->
          ()

    (* The same defect one level up, and the reason why a plain UNIQUE is not
       sufficient there: [zkapp_accounts.verification_key_id] is nullable, and a
       btree unique index treats two NULLs as distinct. [Zkapp_account.default]
       has no verification key, so this test uses the NULL case. The unique
       index [zkapp_accounts_content_key] is over an expression that replaces
       the NULL. *)
    let%test_unit "Zkapp_account: the same content is stored once, a duplicate \
                   row is rejected, with a NULL verification_key_id" =
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      let zkapp_account = Zkapp_account.default in
      assert (Option.is_none zkapp_account.verification_key) ;
      let%bind id =
        Processor.Zkapp_account.add_if_doesn't_exist conn zkapp_account
        >>| ok_exn
      in
      let%bind id_again =
        Processor.Zkapp_account.add_if_doesn't_exist conn zkapp_account
        >>| ok_exn
      in
      [%test_eq: int] ~message:"stored once" id id_again ;
      let%bind row = Processor.Zkapp_account.load conn id >>| ok_exn in
      [%test_eq: int option] None row.verification_key_id ;
      let plain_insert =
        Mina_caqti.insert_into_cols_returning ~returning:("id", Caqti_type.int)
          ~table_name:Processor.Zkapp_account.table_name
          ~cols:
            (Processor.Zkapp_account.Fields.names, Processor.Zkapp_account.typ)
          ()
      in
      match%map plain_insert.run conn row with
      | Ok _ ->
          failwith
            "a duplicate zkapp_accounts row was accepted: \
             zkapp_accounts_content_key is missing, or it treats two NULL \
             verification_key_id values as distinct"
      | Error _ ->
          ()

    (* The archive must also run on a database that does not have the
       constraints: one that [upgrade.sql] did not change yet, or one after
       [downgrade.sql]. Such a database can hold duplicate rows. A lookup must
       then give the row with the lowest id, the row that [upgrade.sql] keeps,
       and must not fail. The constraint is dropped in a transaction that is
       rolled back, so the database is not changed. *)
    let%test_unit "Zkapp_states: without the constraint, duplicate rows do not \
                   break the lookup" =
      let (module Conn : Mina_caqti.CONNECTION) = Lazy.force conn_lazy in
      let conn = (module Conn : Mina_caqti.CONNECTION) in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      let app_state = Zkapp_account.default.app_state in
      let%bind id =
        Processor.Zkapp_states.add_if_doesn't_exist conn app_state >>| ok_exn
      in
      let%bind row = Processor.Zkapp_states.load conn id >>| ok_exn in
      let plain_insert =
        Mina_caqti.insert_into_cols_returning ~returning:("id", Caqti_type.int)
          ~table_name:Processor.Zkapp_states.table_name
          ~cols:(Processor.Zkapp_states.names, Processor.Zkapp_states.typ)
          ()
      in
      let%bind () = Conn.start () >>| ok_exn in
      let%bind result =
        let open Deferred.Result.Let_syntax in
        let%bind () =
          Conn.exec
            (Mina_caqti.exec_req Caqti_type.unit
               "ALTER TABLE zkapp_states DROP CONSTRAINT \
                zkapp_states_elements_key" )
            ()
        in
        let%bind duplicate_id = plain_insert.run conn row in
        let%map found =
          Processor.Zkapp_states.add_if_doesn't_exist conn app_state
        in
        (duplicate_id, found)
      in
      let%map () = Conn.rollback () >>| ok_exn in
      let duplicate_id, found = Mina_caqti.ok_exn result in
      assert (duplicate_id > id) ;
      [%test_eq: int] ~message:"the row with the lowest id" id found

    (* The race itself: writers on different connections add the same new
       content at the same time. Each must get the same id. With the SELECT and
       then INSERT, more than one of them found no row and inserted. *)
    let%test_unit "Zkapp_account: concurrent writers of the same new content \
                   get the same row" =
      let conn = Lazy.force conn_lazy in
      let pool = Lazy.force conn_pool_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      (* An app state that no row has yet, so that zkapp_states and
         zkapp_accounts both get a new row. *)
      let zkapp_account =
        { Zkapp_account.default with
          app_state =
            Zkapp_state.V.init ~f:(fun _ -> Snark_params.Tick.Field.random ())
        }
      in
      (* The tables below the three under test are written first, one writer at
         a time: zkapp_field still has the SELECT and then INSERT, and a race
         there is not what this test is about. *)
      let%bind _ =
        Processor.Zkapp_account.add_if_doesn't_exist conn Zkapp_account.default
        >>| ok_exn
      in
      let%bind _ =
        Mina_caqti.deferred_result_list_map
          (Zkapp_state.V.to_list zkapp_account.app_state)
          ~f:(Processor.Zkapp_field.add_if_doesn't_exist conn)
        >>| ok_exn
      in
      let%map ids =
        Deferred.List.init ~how:`Parallel 8 ~f:(fun _ ->
            Mina_caqti.Pool.use
              (fun conn ->
                Processor.Zkapp_account.add_if_doesn't_exist conn zkapp_account
                )
              pool
            >>| ok_exn )
      in
      [%test_eq: int list] (List.init 8 ~f:(Fn.const (List.hd_exn ids))) ids

    (* A test that [Processor.Token.add_all_if_don't_exist] will succeed for an
       arbitrary tree of token IDs, and that calling it makes it safe for
       [Processor.Token.add_all_if_don't_exist] to be run on the tokens in the
       tree in arbitrary order. *)
    let%test_unit "Token: insert randomized token tree in dependency order" =
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      (* Generate a tree of token IDs but presented in random order - one token
         will have no owner, and the rest will have an owner in the list *)
      let tree = Quickcheck.random_value (Token_id.gen_token_tree ~length:30) in
      let%bind () =
        match%map Processor.Token.add_all_if_don't_exist conn tree with
        | Ok () ->
            ()
        | Error e ->
            failwith @@ Caqti_error.show e
      in
      (* Now try retrieving the database indices of the tokens in a random
         order *)
      let shuffled_tokens = List.map (List.permute tree) ~f:fst in
      match%map
        let open Deferred.Result.Let_syntax in
        Mina_stdlib.Deferred.Result.List.iter shuffled_tokens
          ~f:(fun token_id ->
            let%map _ = Processor.Token.add_if_doesn't_exist conn token_id in
            () )
      with
      | Ok () ->
          ()
      | Error e ->
          failwith @@ Caqti_error.show e

    (* Regression test for the [tokens_value_key] (UNIQUE on [tokens.value])
       violation. A custom token can already be present in [tokens] with an
       owner set (inserted while processing a block). A later code path that
       does not populate [Token_owners] -- notably [add_genesis_accounts] at
       archive startup with --config-file -- re-adds the same token as
       ownerless. The no-owner branch of [Token.add_if_doesn't_exist] must
       reuse the existing row; before the fix it selected by the full
       {value; NULL; NULL} tuple, missed the owned row, and the subsequent
       INSERT violated [tokens_value_key]. *)
    let%test_unit "Token: re-adding an owned token as ownerless reuses the \
                   existing row" =
      let conn = Lazy.force conn_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      let tree = Quickcheck.random_value (Token_id.gen_token_tree ~length:1) in
      let owned_token_id, _owner = List.last_exn tree in
      match%map
        let open Deferred.Result.Let_syntax in
        let%bind () = Processor.Token.add_all_if_don't_exist conn tree in
        let%bind owned_id = Processor.Token.find conn owned_token_id in
        Token_id.Table.clear Processor.Token_owners.owner_tbl ;
        let%map reused_id =
          Processor.Token.add_if_doesn't_exist conn owned_token_id
        in
        [%test_result: int] ~expect:owned_id reused_id
      with
      | Ok () ->
          ()
      | Error e ->
          failwith @@ Caqti_error.show e

    (* Regression test for the hardfork "fork genesis" bug that breaks Rosetta
       balance reconciliation at the fork boundary. A hard fork restarts the
       chain at a genesis block whose [blockchain_length] is [fork.blockchain_length
       + 1] (not 1). When such a block is present in the archive but was ingested
       WITHOUT its ledger accounts (e.g. the archive was never (re)started with
       the fork [--config-file]), [accounts_accessed] is empty for it, so Rosetta
       reports zero balances at the fork block. [add_genesis_accounts] -- the
       routine the [populate-genesis-accounts] toolbox command invokes -- must
       backfill the full fork genesis ledger onto that existing block. *)
    let%test_unit "Accounts_accessed: add_genesis_accounts backfills the fork \
                   genesis ledger onto an existing fork genesis block" =
      let pool = Lazy.force conn_pool_lazy in
      Thread_safe.block_on_async_exn
      @@ fun () ->
      let num_accounts = 3 in
      let accounts =
        List.init num_accounts ~f:(fun i ->
            let pk = Public_key.compress (Keypair.create ()).public_key in
            { Runtime_config.Accounts.Single.default with
              pk = Public_key.Compressed.to_base58_check pk
            ; balance = Currency.Balance.of_mina_int_exn (1000 + i)
            } )
      in
      (* [fork.state_hash] is only parsed (not validated against a real block),
         so any well-formed state hash works. *)
      let fork_state_hash =
        State_hash.to_base58_check
          (Quickcheck.random_value
             ~seed:(`Deterministic "fork-genesis-accounts-test") State_hash.gen )
      in
      let runtime_config =
        { Runtime_config.default with
          proof =
            Some
              (Runtime_config.Proof_keys.make
                 ~fork:
                   { Runtime_config.Fork_config.state_hash = fork_state_hash
                   ; blockchain_length = 100 (* genesis block height => 101 *)
                   ; global_slot_since_genesis = 100
                   }
                 () )
        ; ledger = Some (Runtime_config.ledger_of_accounts accounts)
        }
      in
      (* Derive the precomputed values (and hence the exact fork genesis block)
         the same way [add_genesis_accounts] does internally, so the block we
         insert below is the very block it will later look up and backfill. *)
      let (module G) = Genesis_constants.profiled () in
      let%bind precomputed_values =
        match%map
          Genesis_ledger_helper.init_from_config_file ~logger
            ~proof_level:G.proof_level ~genesis_constants ~constraint_constants
            ~cli_proof_level:None runtime_config
        with
        | Ok precomputed_values ->
            precomputed_values
        | Error err ->
            failwithf "init_from_config_file: %s" (Error.to_string_hum err) ()
      in
      let genesis_block =
        let With_hash.{ data = block; hash = the_hash }, _ =
          Mina_block.genesis ~precomputed_values
        in
        With_hash.{ data = block; hash = the_hash }
      in
      let count_accounts_accessed block_id =
        match%map
          Mina_caqti.Pool.use
            (fun (module Conn : Mina_caqti.CONNECTION) ->
              Conn.find
                (Mina_caqti.find_req Caqti_type.int Caqti_type.int
                   "SELECT COUNT(*) FROM accounts_accessed WHERE block_id = ?" )
                block_id )
            pool
        with
        | Ok count ->
            count
        | Error e ->
            failwith @@ Caqti_error.show e
      in
      (* Reproduce the production state: the fork genesis block is present in the
         archive but was ingested with NO ledger accounts attached. *)
      let%bind genesis_block_id =
        match%map
          Mina_caqti.Pool.use
            (fun (module Conn : Mina_caqti.CONNECTION) ->
              Processor.Block.add_if_doesn't_exist
                (module Conn)
                ~logger
                ~constraint_constants:precomputed_values.constraint_constants
                genesis_block ~accounts_accessed:[] ~accounts_created:[] )
            pool
        with
        | Ok genesis_block_id ->
            genesis_block_id
        | Error e ->
            failwith @@ Caqti_error.show e
      in
      let%bind before = count_accounts_accessed genesis_block_id in
      (* The bug: the fork genesis block has no accounts_accessed rows. *)
      [%test_result: int] ~expect:0 before ;
      let%bind () =
        Processor.add_genesis_accounts ~logger
          ~runtime_config_opt:(Some runtime_config) ~genesis_constants
          ~chunks_length:100 ~constraint_constants pool
      in
      let%bind after = count_accounts_accessed genesis_block_id in
      (* The fix: every fork genesis ledger account is now attached to the
         fork genesis block. *)
      [%test_result: int] ~expect:num_accounts after ;
      (* A second run must be safe. When a run stops part way (for example on
         a duplicate zkApp row, which fails only the accounts that hit it),
         the operator runs the command again on a block that already has most
         of its accounts. Reproduce that: delete one account, then give the
         full ledger to the batch insert that [add_genesis_accounts] uses. The
         missing row must come back. The rows that are there must be found by
         content and not inserted again, which would violate
         accounts_accessed_pkey.

         [add_genesis_accounts] is not called a second time here: it loads the
         genesis ledger again, and a second RocksDB handle on the same ledger
         directory in one process fails on the LOCK file. Each toolbox run is a
         new process, so this is a limit of the test, not of the command. *)
      let%bind batch =
        let ledger =
          Precomputed_values.genesis_ledger precomputed_values |> Lazy.force
        in
        let%map account_ids = Mina_ledger.Ledger.accounts ledger in
        Account_id.Set.to_list account_ids
        |> List.map ~f:(fun acct_id ->
               let loc =
                 Option.value_exn
                   (Mina_ledger.Ledger.location_of_account ledger acct_id)
               in
               ( Mina_ledger.Ledger.index_of_account_exn ledger acct_id
               , Option.value_exn (Mina_ledger.Ledger.get ledger loc) ) )
      in
      let%bind () =
        Mina_caqti.Pool.use
          (fun (module Conn : Mina_caqti.CONNECTION) ->
            Conn.exec
              (Mina_caqti.exec_req Caqti_type.int
                 "DELETE FROM accounts_accessed WHERE ctid IN (SELECT ctid \
                  FROM accounts_accessed WHERE block_id = ? LIMIT 1)" )
              genesis_block_id )
          pool
        >>| ok_exn
      in
      let%bind partial = count_accounts_accessed genesis_block_id in
      [%test_result: int] ~expect:(num_accounts - 1) partial ;
      let%bind _ =
        Mina_caqti.Pool.use
          (fun (module Conn : Mina_caqti.CONNECTION) ->
            Processor.Accounts_accessed.add_accounts_if_don't_exist
              (module Conn)
              genesis_block_id batch )
          pool
        >>| ok_exn
      in
      let%map after_rerun = count_accounts_accessed genesis_block_id in
      [%test_result: int] ~expect:num_accounts after_rerun

    (*
    let%test_unit "Block: read and write with pruning" =
      let conn = Lazy.force conn_lazy in
      Quickcheck.test ~trials:20
        ( Quickcheck.Generator.with_size ~size:10
        @@ Quickcheck_lib.gen_imperative_list
             (Transition_frontier.For_tests.gen_genesis_breadcrumb
                ~precomputed_values ())
             (Transition_frontier.Breadcrumb.For_tests.gen_non_deferred
                ?logger:None ~precomputed_values ~verifier
                ?trust_system:None
                ~accounts_with_secret_keys:(Lazy.force Genesis_ledger.accounts))
        )
        ~f:(fun breadcrumbs ->
          Thread_safe.block_on_async_exn
          @@ fun () ->
          let reader, writer =
            Strict_pipe.create ~name:"archive"
              (Buffered (`Capacity 100, `Overflow Crash))
          in
          let delete_older_than = 7 in
          let processor_deferred_computation =
            Processor.run
              ~constraint_constants:precomputed_values.constraint_constants
              conn reader ~logger ~delete_older_than:(Some delete_older_than)
          in
          let diffs =
            List.map
              ~f:(fun breadcrumb ->
                Diff.Transition_frontier
                  (Diff.Builder.breadcrumb_added ~logger breadcrumb) )
              breadcrumbs
          in
          let max_height =
            List.fold ~init:Unsigned.UInt32.zero breadcrumbs
              ~f:(fun prev_max breadcrumb ->
                breadcrumb |> Transition_frontier.Breadcrumb.blockchain_length
                |> Unsigned.UInt32.max prev_max )
          in
          List.iter diffs ~f:(Strict_pipe.Writer.write writer) ;
          Strict_pipe.Writer.close writer ;
          let%bind () = processor_deferred_computation in
          match%map
            Processor.deferred_result_list_fold breadcrumbs ~init:()
              ~f:(fun () breadcrumb ->
                let open Deferred.Result.Let_syntax in
                let height =
                  breadcrumb
                  |> Transition_frontier.Breadcrumb.blockchain_length
                in
                match%bind
                  Processor.Block.find_opt conn
                    ~state_hash:
                      (Transition_frontier.Breadcrumb.state_hash breadcrumb)
                with
                | Some id ->
                    if
                      Unsigned.UInt32.(
                        height < sub max_height (of_int delete_older_than))
                    then
                      Error.raise
                        (Error.createf
                           !"The block with id %i was not pruned correctly: \
                             height %i < max_height %i - delete_older_than %i"
                           id
                           (Unsigned.UInt32.to_int height)
                           (Unsigned.UInt32.to_int max_height)
                           delete_older_than)
                    else
                      let%map.Async () =
                        Deferred.List.iter
                          (Transition_frontier.Breadcrumb.commands breadcrumb)
                          ~f:(fun cmd ->
                            match%map.Async
                              Processor.User_command.find conn
                                ~transaction_hash:
                                  (Transaction_hash.hash_command
                                     (User_command.forget_check cmd.data))
                            with
                            | Ok (Some _) ->
                                ()
                            | Ok None ->
                                Error.raise
                                  (Error.createf
                                     !"The user command %{sexp: \
                                       User_command.t} was pruned when it \
                                       should not have been"
                                     (User_command.forget_check cmd.data))
                            | Error e ->
                                failwith @@ Caqti_error.show e )
                      in
                      Ok ()
                | None ->
                    if
                      Unsigned.UInt32.(
                        height >= sub max_height (of_int delete_older_than))
                    then
                      Error.raise
                        (Error.createf
                           !"A block was pruned incorrectly: height %i >= \
                             max_height %i - delete_older_than %i "
                           (Unsigned.UInt32.to_int height)
                           (Unsigned.UInt32.to_int max_height)
                           delete_older_than)
                    else
                      let%map.Async () =
                        Deferred.List.iter
                          (Transition_frontier.Breadcrumb.commands breadcrumb)
                          ~f:(fun cmd ->
                            match%map.Async
                              Processor.User_command.find conn
                                ~transaction_hash:
                                  (Transaction_hash.hash_command
                                     (User_command.forget_check cmd.data))
                            with
                            | Ok None ->
                                ()
                            | Ok (Some _) ->
                                Error.raise
                                  (Error.createf
                                     !"The user command %{sexp: \
                                       User_command.t} was not pruned when it \
                                       should have been"
                                     (User_command.forget_check cmd.data))
                            | Error e ->
                                failwith @@ Caqti_error.show e )
                      in
                      Ok () )
          with
          | Ok () ->
              ()
          | Error e ->
              failwith @@ Caqti_error.show e )
    *)
  end )
