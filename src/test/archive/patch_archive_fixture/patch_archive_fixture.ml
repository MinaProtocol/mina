open Async
open Mina_automation

let () =
  Command.async
    ~summary:
      "Patch released archive data in a database, so that the current replayer \
       can replay it"
    (let%map_open.Command archive_uri =
       flag "--archive-uri" (required string)
         ~doc:"URI database that the archive data was loaded into"
     and folder =
       flag "--network-data-folder" (required string)
         ~doc:"DIR folder with the archive data, such as sample_db"
     in
     fun () ->
       Released_fixture.patch_db ~connection:(Psql.Conn_str archive_uri)
         (Network_data.create folder) )
  |> Command.run
