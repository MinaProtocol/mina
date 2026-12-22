(* test_ledger_bucket.ml -- reading the list of exports *)

open Core
open Treasury_monitor_lib

let check name expected text =
  Alcotest.(check string)
    name
    (Sexp.to_string ([%sexp_of: Ledger_bucket.page option] expected))
    (Sexp.to_string
       ([%sexp_of: Ledger_bucket.page option]
          (Result.ok (Ledger_bucket.page_of_string text)) ) )

let test_page () =
  check "last page"
    (Some { objects = [ "a"; "b" ]; next = None })
    {|{"items": [{"name": "a"}, {"name": "b"}]}|} ;
  check "empty page before others"
    (Some { objects = []; next = Some "token" })
    {|{"nextPageToken": "token"}|} ;
  check "no objects" (Some { objects = []; next = None }) "{}" ;
  check "not a list" None "<html>"

let () =
  Alcotest.run "ledger_bucket"
    [ ("ledger_bucket", [ Alcotest.test_case "page" `Quick test_page ]) ]
