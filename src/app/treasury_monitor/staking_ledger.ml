(* staking_ledger.ml -- the voting weights of a staking ledger, read from the
   output of `mina ledger export` and checked against the ledger's root. *)

open Core
open Signature_lib
open Mina_base

type t =
  { balances : Bigint.t Public_key.Compressed.Map.t
  ; weights : Bigint.t Public_key.Compressed.Map.t
  }

let find map key = Map.find map key |> Option.value ~default:Bigint.zero

let balance t = find t.balances

let weight t = find t.weights

(* As the contract does, this counts the default token only, and gives the
   whole balance of an account to its delegate. *)
let of_accounts accounts =
  let empty = Public_key.Compressed.Map.empty in
  List.fold accounts ~init:{ balances = empty; weights = empty }
    ~f:(fun t (account : Account.t) ->
      if Token_id.equal account.token_id Token_id.default then
        let balance =
          Bigint.of_string
            (Unsigned.UInt64.to_string
               (Currency.Balance.to_uint64 account.balance) )
        in
        let add map key =
          Map.update map key
            ~f:(Option.value_map ~default:balance ~f:(Bigint.( + ) balance))
        in
        { balances = add t.balances account.public_key
        ; weights =
            Option.value_map account.delegate ~default:t.weights
              ~f:(add t.weights)
        }
      else t )

(* The accounts fill the leaves from the left. *)
let root ~depth accounts =
  let rec go ~height ~empty hashes =
    if height = depth then
      match hashes with [||] -> empty | hashes -> hashes.(0)
    else
      let length = Array.length hashes in
      let parents =
        Array.init
          ((length + 1) / 2)
          ~f:(fun i ->
            let left = hashes.(2 * i) in
            let right =
              if (2 * i) + 1 < length then hashes.((2 * i) + 1) else empty
            in
            Ledger_hash.merge ~height left right )
      in
      go ~height:(height + 1)
        ~empty:(Ledger_hash.merge ~height empty empty)
        parents
  in
  go ~height:0
    ~empty:(Ledger_hash.of_digest (Lazy.force Account.empty_digest))
    (Array.of_list_map accounts ~f:(fun account ->
         Ledger_hash.of_digest (Account.digest account) ) )

let filename ~dir hash = dir ^/ Ledger_hash.to_base58_check hash ^ ".json"

let load ~depth ~dir hash =
  let file = filename ~dir hash in
  if not (Sys.file_exists_exn file) then
    Or_error.errorf "there is no staking ledger %s" file
  else
    Or_error.tag ~tag:(sprintf "staking ledger %s" file)
    @@ Or_error.try_with_join (fun () ->
           let open Or_error.Let_syntax in
           let%bind accounts =
             Yojson.Safe.from_file file |> Runtime_config.Accounts.of_yojson
             |> Result.map_error ~f:Error.of_string
           in
           let accounts =
             List.map (Genesis_ledger_helper.Accounts.to_full accounts) ~f:snd
           in
           let actual = root ~depth accounts in
           if Ledger_hash.equal actual hash then Ok (of_accounts accounts)
           else
             Or_error.errorf "its root is %s"
               (Ledger_hash.to_base58_check actual) )
