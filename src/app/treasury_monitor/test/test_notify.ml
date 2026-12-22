(* test_notify.ml -- which alerts are sent *)

open Core
open Treasury_monitor_lib

let alert ?error severity message : Audit.alert = { severity; message; error }

let check name expected ~sent alerts =
  let show = [%sexp_of: (Notify.event * Audit.severity * string) list] in
  Alcotest.(check string)
    name
    (Sexp.to_string (show expected))
    (Sexp.to_string
       (show (Notify.changes ~sent:(String.Map.of_alist_exn sent) alerts)) )

let test_changes () =
  check "critical alerts first"
    [ (Started, Critical, "b"); (Started, Warning, "a") ]
    ~sent:[]
    [ alert Warning "a"; alert Critical "b" ] ;
  check "known already" [] ~sent:[ ("a", Critical) ] [ alert Critical "a" ] ;
  check "another error is not news" []
    ~sent:[ ("a", Critical) ]
    [ alert Critical "a" ~error:(Error.of_string "another") ] ;
  check "over" [ (Over, Critical, "a") ] ~sent:[ ("a", Critical) ] [] ;
  check "more severe"
    [ (Started, Critical, "a") ]
    ~sent:[ ("a", Warning) ]
    [ alert Critical "a" ]

let () =
  Alcotest.run "notify"
    [ ("notify", [ Alcotest.test_case "changes" `Quick test_changes ]) ]
