(* The compiler checks the query of [Queries.Send_zkapp] against the daemon's
   schema, but not its variables. Run it here against a [sendZkapp] mutation
   that takes the daemon's own input type and returns the id of the zkApp
   command it received. *)
let%test_unit "the sendZkapp request carries the zkApp command unchanged" =
  let open Core in
  let open Async in
  let schema =
    let open Mina_graphql.Schema in
    let zkapp =
      obj "Zkapp" ~fields:(fun _ ->
          [ field "id" ~typ:(non_null string)
              ~args:Arg.[]
              ~resolve:(fun _ zkapp_command ->
                Mina_transaction.Transaction_id.to_base64
                  (Zkapp_command zkapp_command) )
          ] )
    in
    let payload =
      obj "SendZkappPayload" ~fields:(fun _ ->
          [ field "zkapp" ~typ:(non_null zkapp)
              ~args:Arg.[]
              ~resolve:(fun _ zkapp_command -> zkapp_command)
          ] )
    in
    schema []
      ~mutations:
        [ field "sendZkapp" ~typ:(non_null payload)
            ~args:
              Arg.
                [ arg "input"
                    ~typ:
                      (non_null Mina_graphql.Types.Input.SendZkappInput.arg_typ)
                ]
            ~resolve:(fun _ () zkapp_command -> zkapp_command)
        ]
  in
  let zkapp_command =
    let dummy : Mina_base.Zkapp_command.Stable.Latest.t =
      Lazy.force
        (Mina_base.Zkapp_command.dummy
           ~signature_kind:Mina_signature_kind.Testnet )
      |> Mina_base.Zkapp_command.read_all_proofs_from_disk
    in
    let fee_payer = dummy.fee_payer in
    let body =
      { fee_payer.body with fee = Currency.Fee.of_mina_string_exn "1" }
    in
    { dummy with fee_payer = { fee_payer with body } }
  in
  let request = Mina_graphql_client.Queries.Send_zkapp.make zkapp_command in
  let variables =
    match request#variables with
    | `Assoc variables ->
        (variables :> (string * Graphql_parser.const_value) list)
    | _ ->
        failwith "the variables are not an object"
  in
  let query = Graphql_parser.parse request#query |> Result.ok_or_failwith in
  let response =
    Thread_safe.block_on_async_exn (fun () ->
        match%map Graphql_async.Schema.execute schema () ~variables query with
        | Ok (`Response response) ->
            request#parse (Yojson.Basic.Util.member "data" response)
        | Ok (`Stream _) ->
            failwith "unexpected stream"
        | Error error ->
            failwith (Yojson.Basic.to_string error) )
  in
  [%test_eq: Mina_base.User_command.Stable.Latest.t] response.sendZkapp.zkapp.id
    (Zkapp_command zkapp_command)
