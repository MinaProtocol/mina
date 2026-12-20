(** Testing
    -------
    Component:  Mina base
    Invocation: dune exec src/lib/mina_base/test/main.exe -- test '^public key hashes$'
    Subject:    Test public key hash encodings.
 *)

open Core_kernel
open Mina_base
open Public_key_hash

let base58_check_round_trips () =
  Quickcheck.test ~trials:300 gen ~f:(fun t ->
      [%test_eq: t] t (of_base58_check_exn (to_base58_check t)) )

let json_round_trips () =
  Quickcheck.test ~trials:300 gen ~f:(fun t ->
      [%test_eq: t] t (Result.ok_or_failwith (of_yojson (to_yojson t))) )

let base58_check_stable () =
  [%test_eq: string]
    (to_base58_check Snark_params.Tick.Field.one)
    "21KmqVL8YNWBXWW9DxNquq4uAWFzijZKXNNX7KFPoJHAht9MdLK"

let public_key_is_rejected () =
  let public_key =
    Signature_lib.Public_key.Compressed.(
      to_base58_check (Quickcheck.random_value gen))
  in
  [%test_pred: t Or_error.t] Result.is_error (of_base58_check public_key)

let of_public_key_stable () =
  let public_key =
    Signature_lib.Public_key.Compressed.of_base58_check_exn
      "B62qiy32p8kAKnny8ZFwoMhYpBppM1DWVCqAPBYNcXnsAHhnfAAuXgg"
  in
  [%test_eq: string]
    (to_base58_check (of_public_key public_key))
    "21cqZHZYPdpE45SZ6aooJjbR2AzJCxJiPZbE9GZ65oJXdXdYC6F"

let checked_agrees_with_unchecked () =
  let module Compressed = Signature_lib.Public_key.Compressed in
  let check =
    Snark_params.Tick.Test.test_equal ~equal ~sexp_of_t Compressed.typ typ
      Checked.of_public_key of_public_key
  in
  check Compressed.empty ;
  Quickcheck.test ~trials:20 Compressed.gen ~f:check
