open Core
open Async
module Client = Graphql_lib.Client

let run_exn ~f query_obj (uri : Uri.t Cli_lib.Flag.Types.with_name) =
  let log_location_detail =
    if Cli_lib.Flag.Uri.is_localhost uri.value then
      " (in `~/.mina-config/mina.log`)"
    else ""
  in
  match%bind f query_obj uri.value with
  | Ok r ->
      Deferred.return r
  | Error (`Failed_request e)
    when Uri.equal uri.value Cli_lib.Flag.Uri.Client.default_admin ->
      eprintf
        "Error: This command needs the daemon's admin GraphQL server, and its \
         request to %s failed:\n\
        \  %s\n\
         - The daemon might not be running, or it might still be starting. See \
         its logs for details.\n\
         - This server only accepts connections from the machine that the \
         daemon runs on. Run `mina client` there.\n\
         - If the daemon was started with another `--admin-graphql-port`, add \
         flag %s with that port.\n\
         - Older daemons do not have this server. Add flag %s with the \
         daemon's `--rest-port` (default: %d).\n\
         %!"
        (Uri.to_string uri.value) e uri.name uri.name
        Cli_lib.Flag.Port.default_rest ;
      exit 17
  | Error (`Failed_request e) ->
      eprintf
        "Error: Unable to connect to Mina daemon.\n\
         - The daemon might not be running. See logs%s for details.\n\
        \  Run `mina daemon -help` to see how to start daemon.\n\
         - If you just started the daemon, wait a minute for the GraphQL \
         server to start.\n\
         - Alternatively, the daemon may not be running the GraphQL server on \
         %s.\n\
        \  If so, add flag %s with correct port when running this command.\n\
         Error message: %s\n\
         %!"
        log_location_detail (Uri.to_string uri.value) uri.name e ;
      exit 17
  | Error (`Graphql_error e) ->
      eprintf "❌ Error: %s\n" e ;
      exit 17

let query query_obj (uri : Uri.t Cli_lib.Flag.Types.with_name) =
  Client.query query_obj uri.value

let query_exn query_obj port = run_exn ~f:Client.query query_obj port

let query_json_exn query_obj port = run_exn ~f:Client.query_json query_obj port
