(* fork-candidate confirmations: the blocks from the fork block's slot up to
   the given latest block, and a failure that names each block for what it
   is. *)

open Core
open Async
open Archive_hardfork_toolbox_lib
module B = Synthetic_archive

(* genesis - a - fork - e1 - e2 (latest); slots are [height - 1]. *)
let scenario () =
  let s = B.create () in
  let block ?parent name height = B.block s ?parent ~name ~height B.Pending in
  let genesis = block "genesis" 1 in
  let a = block ~parent:genesis "a" 2 in
  let fork = block ~parent:a "fork" 3 in
  let e1 = block ~parent:fork "e1" 4 in
  let latest = block ~parent:e1 "e2" 5 in
  (s, latest)

let fork_slot = 2

let result =
  Alcotest.testable
    (fun fmt -> function
      | Logic.Success ->
          Format.pp_print_string fmt "Success"
      | Failure message ->
          Format.fprintf fmt "Failure %S" message )
    Poly.equal

let check (db : B.Db.t) ~latest ~required_confirmations =
  Logic.confirmations_check ~postgres_uri:db.uri
    ~latest_state_hash:(B.state_hash latest) ~fork_slot ~required_confirmations
    ()
  >>| function [ { Logic.result; _ } ] -> Ok result | _ -> assert false

let counts_and_names_the_blocks server_uri () =
  let s, latest = scenario () in
  (* [Logic.confirmations_check] leaves its connection pool open, so the
     database cannot be dropped in this process; the next run drops it first. *)
  B.Db.with_fresh ~keep:true ~server_uri ~name:"test_toolbox_confirmations"
    (fun db ->
      let open Deferred.Or_error.Let_syntax in
      let%bind (_ : B.built) = B.materialize s db in
      (* fork, e1 and e2 *)
      let%bind found = check db ~latest ~required_confirmations:3 in
      Alcotest.check result "enough confirmations" Logic.Success found ;
      let%map found = check db ~latest ~required_confirmations:4 in
      Alcotest.check result "too few confirmations"
        (Logic.Failure
           (sprintf
              "Expected at least 4 confirmations for the fork block at slot 2 \
               on the chain ending with %s, however got only 3"
              (B.state_hash latest) ) )
        found )

let tests ~server_uri =
  let run f () =
    Thread_safe.block_on_async_exn (f server_uri) |> Or_error.ok_exn
  in
  [ ( "confirmations"
    , [ ("counts and names the blocks", `Quick, run counts_and_names_the_blocks)
      ] )
  ]
