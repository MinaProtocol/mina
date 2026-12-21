(* Tests for the GraphQL server's request signing (--graphql-auth-keys), through
   the callback the daemon serves GraphQL with. *)

let%test_module "GraphQL server with auth keys" =
  ( module struct
    open Core
    open Async
    module Server = Init.Mina_run.Graphql_cohttp_async

    let run f = Thread_safe.block_on_async_exn f

    (* Every run of the [bump] mutation increments this. *)
    let bumps = ref 0

    let schema =
      Graphql_async.Schema.(
        schema
          [ field "ping" ~typ:(non_null string)
              ~args:Arg.[]
              ~resolve:(fun _ () -> "pong")
          ]
          ~mutations:
            [ field "bump" ~typ:(non_null int)
                ~args:Arg.[]
                ~resolve:(fun _ () -> incr bumps ; !bumps)
            ])

    let secret_key, public_key = Itn_crypto.generate_keypair ()

    let signature body =
      sprintf "Signature %s %s"
        (Itn_crypto.pubkey_to_base64 public_key)
        (Itn_crypto.sign ~key:secret_key body)

    let ping = {|{"query":"{ ping }"}|}

    let bump = {|{"query":"mutation { bump }"}|}

    let bump_in_url = "/graphql?query=mutation%20%7B%20bump%20%7D"

    (* Sends a request to a server that requires [public_key]'s signature (or
       none, with [~auth_keys:false]). [~signed] signs [body]. Returns the
       response status, or "upgrade" for a websocket upgrade, and whether
       [bump] ran. *)
    let send ?(auth_keys = true) ?(signed = true) ?(meth = `POST)
        ?(uri = "/graphql") ?(headers = []) body =
      let callback =
        Server.make_callback
          ?auth_keys:(if auth_keys then Some [ public_key ] else None)
          (fun ~with_seq_no:_ _req -> ())
          schema
      in
      let headers =
        Cohttp.Header.of_list
          ( (if signed then [ ("Authorization", signature body) ] else [])
          @ ( match meth with
            | `POST ->
                [ ("Content-Type", "application/json") ]
            | _ ->
                [] )
          @ headers )
      in
      let req = Cohttp.Request.make ~meth ~headers (Uri.of_string uri) in
      let bumps_before = !bumps in
      let%map response = callback () req (Cohttp_async.Body.of_string body) in
      let status =
        match response with
        | `Response (response, _body) ->
            Cohttp.Code.string_of_status (Cohttp.Response.status response)
        | `Expert _ ->
            "upgrade"
      in
      (status, !bumps > bumps_before)

    let expect ~status ~bumped result =
      [%test_eq: string * bool] result (status, bumped)

    let%test_unit "a signed POST runs" =
      run (fun () ->
          let%map result = send bump in
          expect ~status:"200 OK" ~bumped:true result )

    let%test_unit "an unsigned POST is refused" =
      run (fun () ->
          let%map result = send ~signed:false bump in
          expect ~status:"401 Unauthorized" ~bumped:false result )

    let%test_unit "a signed POST with a query in the URL is refused" =
      run (fun () ->
          let%map result = send ~uri:bump_in_url ping in
          expect ~status:"400 Bad Request" ~bumped:false result )

    let%test_unit "a signed GET is refused" =
      run (fun () ->
          let%map result = send ~meth:`GET ~uri:bump_in_url "" in
          expect ~status:"400 Bad Request" ~bumped:false result )

    let%test_unit "a signed websocket upgrade is refused" =
      run (fun () ->
          let%map result =
            send ~meth:`GET
              ~headers:
                [ ("Connection", "Upgrade")
                ; ("Upgrade", "websocket")
                ; ("Sec-WebSocket-Key", "dGhlIHNhbXBsZSBub25jZQ==")
                ; ("Sec-WebSocket-Version", "13")
                ]
              ""
          in
          expect ~status:"400 Bad Request" ~bumped:false result )

    let%test_unit "without auth keys, a GET query still runs" =
      run (fun () ->
          let%map result =
            send ~auth_keys:false ~signed:false ~meth:`GET
              ~uri:"/graphql?query=%7B%20ping%20%7D" ""
          in
          expect ~status:"200 OK" ~bumped:false result )
  end )
