(** Converts ledgers of the latest release to the current account format, for
    tests that start from data the release wrote. *)

open Core
open Mina_base
module Account = Released_account
module Location = Merkle_ledger.Location

module Hash = struct
  module Arg = struct
    type t = Ledger_hash.Stable.V1.t
    [@@deriving sexp, compare, hash, equal, yojson, bin_io_unversioned]
  end

  include Arg
  include Hashable.Make_binable (Arg)

  let to_base58_check = Ledger_hash.to_base58_check

  let merge = Ledger_hash.merge

  let hash_account = Fn.compose Ledger_hash.of_digest Account.digest

  let empty_account = hash_account Account.empty
end

module Location_binable = struct
  module Arg = struct
    type t = Location.t =
      | Generic of Mina_stdlib.Bigstring.Stable.Latest.t
      | Account of Location.Addr.Stable.Latest.t
      | Hash of Location.Addr.Stable.Latest.t
    [@@deriving bin_io_unversioned, hash, sexp, compare]
  end

  include Hashable.Make_binable (Arg)
end

module Db = Merkle_ledger.Database.Make (struct
  module Key = Signature_lib.Public_key.Compressed
  module Token_id = Token_id
  module Account_id = Account_id

  module Hashed_account_id = struct
    include Account_id

    module Public_key_hash = struct
      include Key

      let of_public_key = Fn.id
    end

    let of_account_id = Fn.id

    let public_key_hash = public_key
  end

  module Balance = struct
    include Currency.Balance

    let to_int = to_nanomina_int
  end

  module Account = Account
  module Hash = Hash
  module Location = Location
  module Location_binable = Location_binable
  module Kvdb = Rocksdb.Database

  module Lookup_keys = Merkle_ledger.Lookup_keys.Sexp (struct
    module Key = Key
    module Token_id = Token_id
    module Account_id = Account_id
  end)
end)

(** [migrate ~depth ~expected_root accounts] converts the released [accounts],
    each given with its index, if they make a ledger of root [expected_root]. *)
let migrate ~depth ~expected_root accounts =
  let root =
    Db.with_ledger ~depth ~f:(fun db ->
        List.map accounts
          ~f:(Tuple2.map_fst ~f:(Db.Addr.of_int_exn ~ledger_depth:depth))
        |> Db.set_batch_accounts db ;
        Db.merkle_root db )
  in
  if Ledger_hash.equal root expected_root then
    Ok (List.map accounts ~f:(Tuple2.map_snd ~f:Account.to_latest))
  else
    Or_error.errorf "released accounts hash to %s, but the ledger hash is %s"
      (Ledger_hash.to_base58_check root)
      (Ledger_hash.to_base58_check expected_root)

let set_accounts db accounts =
  let module Db = Mina_ledger.Ledger.Db in
  List.map accounts
    ~f:(Tuple2.map_fst ~f:(Db.Addr.of_int_exn ~ledger_depth:(Db.depth db)))
  |> Db.set_batch_accounts db
