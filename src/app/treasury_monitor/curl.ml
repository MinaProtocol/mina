(* curl.ml -- HTTP requests with curl *)

open Core
open Async

let run ?stdin args =
  Process.run ~prog:"curl" ?stdin
    ~args:([ "--fail"; "--silent"; "--show-error" ] @ args)
    ()
