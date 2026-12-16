open Core_kernel
open Mina_base

module At_most_two = struct
  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V1 = struct
      type 'a t = Zero | One of 'a option | Two of ('a * 'a option) option
      [@@deriving equal, compare, sexp, yojson]
    end
  end]

  type 'a t = 'a Stable.Latest.t =
    | Zero
    | One of 'a option
    | Two of ('a * 'a option) option
  [@@deriving equal, compare, sexp, yojson]

  let increase t ws =
    match (t, ws) with
    | Zero, [] ->
        Ok (One None)
    | Zero, [ a ] ->
        Ok (One (Some a))
    | One _, [] ->
        Ok (Two None)
    | One _, [ a ] ->
        Ok (Two (Some (a, None)))
    | One _, [ a; a' ] ->
        Ok (Two (Some (a', Some a)))
    | _ ->
        Or_error.error_string "Error incrementing coinbase parts"
end

module At_most_one = struct
  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V1 = struct
      type 'a t = Zero | One of 'a option
      [@@deriving equal, compare, sexp, yojson]
    end
  end]

  type 'a t = 'a Stable.Latest.t = Zero | One of 'a option
  [@@deriving equal, compare, sexp, yojson]

  let increase t ws =
    match (t, ws) with
    | Zero, [] ->
        Ok (One None)
    | Zero, [ a ] ->
        Ok (One (Some a))
    | _ ->
        Or_error.error_string "Error incrementing coinbase parts"
end

module Ft = struct
  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V1 = struct
      type t = Coinbase.Fee_transfer.Stable.V1.t
      [@@deriving equal, compare, sexp, yojson]

      let to_latest = Fn.id
    end
  end]

  type t = Stable.Latest.t [@@deriving equal, compare, sexp, yojson]
end

module Pre_diff_two = struct
  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V2 = struct
      type ('a, 'b) t =
        { completed_works : 'a list
        ; commands : 'b list
        ; coinbase : Ft.Stable.V1.t At_most_two.Stable.V1.t
        ; internal_command_statuses : Transaction_status.Stable.V2.t list
        }
      [@@deriving equal, compare, sexp, yojson]
    end
  end]

  type ('a, 'b) t = ('a, 'b) Stable.Latest.t =
    { completed_works : 'a list
    ; commands : 'b list
    ; coinbase : Ft.t At_most_two.t
    ; internal_command_statuses : Transaction_status.t list
    }
  [@@deriving equal, compare, sexp, yojson]

  let map t ~f1 ~f2 =
    { completed_works = List.map t.completed_works ~f:f1
    ; commands = List.map t.commands ~f:f2
    ; coinbase = t.coinbase
    ; internal_command_statuses = t.internal_command_statuses
    }
end

module Pre_diff_one = struct
  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V2 = struct
      type ('a, 'b) t =
        { completed_works : 'a list
        ; commands : 'b list
        ; coinbase : Ft.Stable.V1.t At_most_one.Stable.V1.t
        ; internal_command_statuses : Transaction_status.Stable.V2.t list
        }
      [@@deriving equal, compare, sexp, yojson]
    end
  end]

  type ('a, 'b) t = ('a, 'b) Stable.Latest.t =
    { completed_works : 'a list
    ; commands : 'b list
    ; coinbase : Ft.t At_most_one.t
    ; internal_command_statuses : Transaction_status.t list
    }
  [@@deriving equal, compare, sexp, yojson]

  let map t ~f1 ~f2 =
    { completed_works = List.map t.completed_works ~f:f1
    ; commands = List.map t.commands ~f:f2
    ; coinbase = t.coinbase
    ; internal_command_statuses = t.internal_command_statuses
    }
end

module Contents = struct
  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V1 = struct
      type ('work, 'command) t =
        { completed_works : 'work list
        ; commands : 'command list
        ; coinbase : Ft.Stable.V1.t option
        ; internal_command_statuses : Transaction_status.Stable.V2.t list
        }
      [@@deriving equal, compare, sexp, yojson]
    end
  end]

  type ('work, 'command) t = ('work, 'command) Stable.Latest.t =
    { completed_works : 'work list
    ; commands : 'command list
    ; coinbase : Ft.t option
    ; internal_command_statuses : Transaction_status.t list
    }
  [@@deriving equal, compare, sexp, yojson]

  let map t ~f1 ~f2 =
    { completed_works = List.map t.completed_works ~f:f1
    ; commands = List.map t.commands ~f:f2
    ; coinbase = t.coinbase
    ; internal_command_statuses = t.internal_command_statuses
    }
end

module Pre_diff_with_at_most_two_coinbase = struct
  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V4 = struct
      type t =
        ( Transaction_snark_work.Stable.V3.t
        , User_command.Stable.V3.t With_status.Stable.V2.t )
        Pre_diff_two.Stable.V2.t
      [@@deriving equal, sexp, yojson]

      let to_latest = Fn.id
    end

    module V3 = struct
      type t =
        ( Transaction_snark_work.Stable.V2.t
        , User_command.Stable.V3.t With_status.Stable.V2.t )
        Pre_diff_two.Stable.V2.t
      [@@deriving equal, sexp, yojson]

      let to_latest (t : t) : Latest.t =
        { t with
          completed_works =
            List.map t.completed_works
              ~f:Transaction_snark_work.Stable.V2.to_latest
        }
    end
  end]

  type t =
    (Transaction_snark_work.t, User_command.t With_status.t) Pre_diff_two.t
end

module Pre_diff_with_at_most_one_coinbase = struct
  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V4 = struct
      type t =
        ( Transaction_snark_work.Stable.V3.t
        , User_command.Stable.V3.t With_status.Stable.V2.t )
        Pre_diff_one.Stable.V2.t
      [@@deriving equal, sexp, yojson]

      let to_latest = Fn.id
    end

    module V3 = struct
      type t =
        ( Transaction_snark_work.Stable.V2.t
        , User_command.Stable.V3.t With_status.Stable.V2.t )
        Pre_diff_one.Stable.V2.t
      [@@deriving equal, sexp, yojson]

      let to_latest (t : t) : Latest.t =
        { t with
          completed_works =
            List.map t.completed_works
              ~f:Transaction_snark_work.Stable.V2.to_latest
        }
    end
  end]

  type t =
    (Transaction_snark_work.t, User_command.t With_status.t) Pre_diff_one.t
end

module Diff = struct
  let coinbase_amount
      ~(constraint_constants : Genesis_constants.Constraint_constants.t)
      ~supercharge_coinbase =
    if supercharge_coinbase then
      Currency.Amount.scale constraint_constants.coinbase_amount
        constraint_constants.supercharged_coinbase_factor
    else Some constraint_constants.coinbase_amount

  let coinbase ~constraint_constants ~supercharge_coinbase = function
    | None ->
        Some Currency.Amount.zero
    | Some (_ : _ Contents.t) ->
        coinbase_amount ~constraint_constants ~supercharge_coinbase

  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V4 = struct
      type t =
        ( Transaction_snark_work.Stable.V3.t
        , User_command.Stable.V3.t With_status.Stable.V2.t )
        Contents.Stable.V1.t
        option
      [@@deriving equal, sexp, yojson]

      let to_latest = Fn.id

      let coinbase = coinbase
    end

    module V3 = struct
      type t =
        Pre_diff_with_at_most_two_coinbase.Stable.V3.t
        * Pre_diff_with_at_most_one_coinbase.Stable.V3.t option
      [@@deriving equal, sexp, yojson]

      (* The transactions of a V3 diff follow the rules of the version that made
         it, which a later diff can't describe. *)
      let to_latest : t -> Latest.t = function
        | ( { completed_works = []
            ; commands = []
            ; coinbase = Zero
            ; internal_command_statuses = []
            }
          , None ) ->
            None
        | _ ->
            failwith "Only an empty V3 staged ledger diff has a later version"

      let coinbase ~constraint_constants ~supercharge_coinbase
          ((first_pre_diff, second_pre_diff_opt) : t) =
        match
          ( first_pre_diff.coinbase
          , Option.value_map second_pre_diff_opt ~default:At_most_one.Zero
              ~f:(fun d -> d.coinbase) )
        with
        | At_most_two.Zero, At_most_one.Zero ->
            Some Currency.Amount.zero
        | _ ->
            coinbase_amount ~constraint_constants ~supercharge_coinbase
    end
  end]

  type t =
    (Transaction_snark_work.t, User_command.t With_status.t) Contents.t option

  let write_all_proofs_to_disk ~signature_kind ~proof_cache_db :
      Stable.Latest.t -> t =
    Option.map
      ~f:
        (Contents.map
           ~f1:(Transaction_snark_work.write_all_proofs_to_disk ~proof_cache_db)
           ~f2:
             (With_status.map
                ~f:
                  (User_command.write_all_proofs_to_disk ~signature_kind
                     ~proof_cache_db ) ) )

  let read_all_proofs_from_disk : t -> Stable.Latest.t =
    Option.map
      ~f:
        (Contents.map ~f1:Transaction_snark_work.read_all_proofs_from_disk
           ~f2:(With_status.map ~f:User_command.read_all_proofs_from_disk) )
end

[%%versioned
module Stable = struct
  [@@@no_toplevel_latest_type]

  module V4 = struct
    type t = { diff : Diff.Stable.V4.t } [@@deriving equal, sexp, yojson]

    let to_latest = Fn.id

    let empty_diff : t = { diff = None }

    let completed_works (t : t) =
      Option.value_map t.diff ~default:[] ~f:(fun d -> d.completed_works)
  end

  module V3 = struct
    type t = { diff : Diff.Stable.V3.t } [@@deriving equal, sexp, yojson]

    let to_latest ({ diff } : t) : Latest.t =
      { diff = Diff.Stable.V3.to_latest diff }

    let empty_diff : t =
      { diff =
          ( { completed_works = []
            ; commands = []
            ; coinbase = At_most_two.Zero
            ; internal_command_statuses = []
            }
          , None )
      }
  end
end]

type t = { diff : Diff.t } [@@deriving fields]

let write_all_proofs_to_disk ~signature_kind ~proof_cache_db t =
  { diff =
      Diff.write_all_proofs_to_disk ~signature_kind ~proof_cache_db
        t.Stable.Latest.diff
  }

let read_all_proofs_from_disk t =
  { Stable.Latest.diff = Diff.read_all_proofs_from_disk t.diff }

module With_valid_signatures_and_proofs = struct
  type diff =
    ( Transaction_snark_work.Checked.t
    , User_command.Valid.t With_status.t )
    Contents.t
    option

  type t = { diff : diff }

  let empty_diff : t = { diff = None }

  let commands t = Option.value_map t.diff ~default:[] ~f:(fun d -> d.commands)
end

module With_valid_signatures = struct
  type diff =
    (Transaction_snark_work.t, User_command.Valid.t With_status.t) Contents.t
    option

  type t = { diff : diff }

  let coinbase ~constraint_constants ~supercharge_coinbase (t : t) =
    Diff.coinbase ~constraint_constants ~supercharge_coinbase t.diff
end

let validate_commands (t : t)
    ~(check :
          User_command.t With_status.t list
       -> (User_command.Valid.t list, 'e) Result.t Async.Deferred.Or_error.t ) :
    (With_valid_signatures.t, 'e) Result.t Async.Deferred.Or_error.t =
  match t.diff with
  | None ->
      Async.Deferred.Or_error.return
        (Ok ({ diff = None } : With_valid_signatures.t))
  | Some d ->
      Async.Deferred.Or_error.map (check d.commands)
        ~f:
          (Result.map ~f:(fun valid_commands ->
               let commands =
                 List.map2_exn d.commands valid_commands ~f:(fun c data ->
                     { With_status.data; status = c.status } )
               in
               ({ diff = Some { d with commands } } : With_valid_signatures.t) )
          )

let forget_proof_checks (d : With_valid_signatures_and_proofs.t) :
    With_valid_signatures.t =
  { diff =
      Option.map d.diff
        ~f:(Contents.map ~f1:Transaction_snark_work.forget ~f2:Fn.id)
  }

let forget (t : With_valid_signatures_and_proofs.t) : t =
  { diff =
      Option.map t.diff
        ~f:
          (Contents.map ~f1:Transaction_snark_work.forget
             ~f2:(With_status.map ~f:User_command.forget_check) )
  }

let commands (t : t) =
  Option.value_map t.diff ~default:[] ~f:(fun d -> d.commands)

let completed_works (t : t) =
  Option.value_map t.diff ~default:[] ~f:(fun d -> d.completed_works)

let net_return
    ~(constraint_constants : Genesis_constants.Constraint_constants.t)
    ~supercharge_coinbase (t : t) =
  let open Currency in
  let open Option.Let_syntax in
  let%bind coinbase =
    Diff.coinbase ~constraint_constants ~supercharge_coinbase t.diff
  in
  let%bind total_reward =
    List.fold
      ~init:(Some (Amount.to_fee coinbase))
      (commands t)
      ~f:(fun sum cmd ->
        let%bind sum = sum in
        Fee.( + ) sum (User_command.fee (With_status.data cmd)) )
  in
  let%bind completed_works_fees =
    List.fold ~init:(Some Fee.zero) (completed_works t) ~f:(fun sum work ->
        let%bind sum = sum in
        Fee.(sum + Transaction_snark_work.fee work) )
  in
  Amount.(of_fee total_reward - of_fee completed_works_fees)

let empty_diff : t = { diff = None }

let is_empty (t : t) = Option.is_none t.diff
