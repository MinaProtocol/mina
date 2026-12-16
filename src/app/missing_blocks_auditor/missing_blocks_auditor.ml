(* missing_blocks_auditor.ml *)

open Core_kernel
open Async
module Audit = Missing_blocks_guardian_lib.Audit

let main ~archive_uri () =
  let logger = Logger.create () in
  let archive_uri = Uri.of_string archive_uri in
  match Mina_caqti.connect_pool ~max_size:128 archive_uri with
  | Error e ->
      [%log fatal]
        ~metadata:[ ("error", `String (Caqti_error.show e)) ]
        "Failed to create a Caqti pool for Postgresql" ;
      exit 1
  | Ok pool -> (
      [%log info] "Successfully created Caqti pool for Postgresql" ;
      match%bind Audit.run ~logger ~pool with
      | Ok report ->
          Core.exit (Audit.exit_code report)
      | Error { message; error } ->
          [%log error] "%s" message ~metadata:[ ("error", `String error) ] ;
          exit 1 )

let () =
  Command.(
    run
      (let open Let_syntax in
      Command.async
        ~summary:"Report state hashes of blocks missing from archive database"
        (let%map archive_uri =
           Param.flag "--archive-uri"
             ~doc:
               "URI URI for connecting to the archive database (e.g., \
                postgres://$USER@localhost:5432/archiver)"
             Param.(required string)
         in
         main ~archive_uri )))
