(* ledger_bucket.ml -- downloads staking ledgers from the public bucket with
   daily exports of mainnet. Its content is not trusted: the caller must check
   the root of a file. *)

open Core
open Async
open Mina_base

let bucket = "mina-staking-ledgers"

type page = { objects : string list; next : string option }
[@@deriving equal, sexp_of]

let page_of_string text =
  Or_error.try_with (fun () ->
      let open Yojson.Safe.Util in
      let page = Yojson.Safe.from_string text in
      let objects =
        match member "items" page with
        | `Null ->
            []
        | items ->
            convert_each (fun item -> to_string (member "name" item)) items
      in
      { objects; next = to_string_option (member "nextPageToken" page) } )

let curl args =
  Process.run ~prog:"curl"
    ~args:([ "--fail"; "--silent"; "--show-error" ] @ args)
    ()

(* The exports of a ledger are named
   [next-]staking-<epoch>-<ledger hash>-<md5>-<time>.json. *)
let list_url ?page_token hash =
  let glob =
    sprintf "*staking-*-%s-*.json" (Ledger_hash.to_base58_check hash)
  in
  Uri.make ~scheme:"https" ~host:"storage.googleapis.com"
    ~path:(sprintf "/storage/v1/b/%s/o" bucket)
    ~query:
      ( [ ("matchGlob", [ glob ]); ("fields", [ "items(name),nextPageToken" ]) ]
      @ Option.value_map page_token ~default:[] ~f:(fun token ->
            [ ("pageToken", [ token ]) ] ) )
    ()

(* The first export of the ledger that [skip] does not exclude. A page can be
   empty although later ones are not. *)
let find ~skip hash =
  let open Deferred.Or_error.Let_syntax in
  let rec go page_token =
    let%bind text =
      curl [ "--max-time"; "60"; Uri.to_string (list_url ?page_token hash) ]
    in
    let%bind { objects; next } = Deferred.return (page_of_string text) in
    match (List.find objects ~f:(Fn.non skip), next) with
    | Some name, _ ->
        return name
    | None, Some token ->
        go (Some token)
    | None, None ->
        Deferred.Or_error.error_string "the bucket has no usable export of it"
  in
  go None

(* Gives up on a transfer that stalls for a minute. *)
let download ~file name =
  let url =
    Uri.make ~scheme:"https" ~host:"storage.googleapis.com"
      ~path:(sprintf "/%s/%s" bucket name)
      ()
  in
  Deferred.Or_error.ignore_m
    (curl
       [ "--speed-limit"
       ; "1000"
       ; "--speed-time"
       ; "60"
       ; "--output"
       ; file
       ; Uri.to_string url
       ] )
