open Core_kernel
open Async
open Mina_base
open Mina_transaction
module Ledger = Mina_ledger.Ledger
module Sparse_ledger = Mina_ledger.Sparse_ledger

module type Monad_with_Or_error_intf = sig
  type 'a t

  include Monad.S with type 'a t := 'a t

  module Or_error : sig
    type nonrec 'a t = 'a Or_error.t t

    include Monad.S with type 'a t := 'a t
  end
end

module Ledger_witness = struct
  type t = { first_pass : Sparse_ledger.t; second_pass : Sparse_ledger.t }
end

module Transaction_with_witness = struct
  [%%versioned
  module Stable = struct
    [@@@no_toplevel_latest_type]

    module V4 = struct
      (* TODO: The statement is redundant here - it can be computed from the
         witness and the transaction
      *)
      type t =
        { transaction_with_status :
            Mina_transaction.Transaction.Stable.V4.t With_status.Stable.V2.t
        ; state_hash : State_hash.Stable.V1.t * State_body_hash.Stable.V1.t
        ; statement : Transaction_snark.Statement.Stable.V3.t
        ; init_stack : Pending_coinbase.Stack_versioned.Stable.V1.t
        ; first_pass_ledger_witness :
            (Mina_ledger.Sparse_ledger.Stable.V4.t[@sexp.opaque])
        ; second_pass_ledger_witness :
            (Mina_ledger.Sparse_ledger.Stable.V4.t[@sexp.opaque])
        ; block_global_slot : Mina_numbers.Global_slot_since_genesis.Stable.V1.t
        }
      [@@deriving sexp, to_yojson]

      let to_latest = Fn.id
    end

    module V3 = struct
      (* TODO: The statement is redundant here - it can be computed from the
         witness and the transaction
      *)
      type t =
        { transaction_with_status :
            Mina_transaction.Transaction.Stable.V3.t With_status.Stable.V2.t
        ; state_hash : State_hash.Stable.V1.t * State_body_hash.Stable.V1.t
        ; statement : Transaction_snark.Statement.Stable.V2.t
        ; init_stack : Pending_coinbase.Stack_versioned.Stable.V1.t
        ; first_pass_ledger_witness :
            (Mina_ledger.Sparse_ledger.Stable.V3.t[@sexp.opaque])
        ; second_pass_ledger_witness :
            (Mina_ledger.Sparse_ledger.Stable.V3.t[@sexp.opaque])
        ; block_global_slot : Mina_numbers.Global_slot_since_genesis.Stable.V1.t
        }
      [@@deriving sexp, to_yojson]

      let to_latest
          ({ transaction_with_status
           ; state_hash
           ; statement
           ; init_stack
           ; first_pass_ledger_witness
           ; second_pass_ledger_witness
           ; block_global_slot
           } :
            t ) : Latest.t =
        { transaction_with_status =
            With_status.map transaction_with_status
              ~f:Mina_transaction.Transaction.Stable.V3.to_latest
        ; state_hash
        ; statement = Transaction_snark.Statement.Stable.V2.to_latest statement
        ; init_stack
        ; first_pass_ledger_witness =
            Mina_ledger.Sparse_ledger.Stable.V3.to_latest
              first_pass_ledger_witness
        ; second_pass_ledger_witness =
            Mina_ledger.Sparse_ledger.Stable.V3.to_latest
              second_pass_ledger_witness
        ; block_global_slot
        }
    end
  end]

  type t =
    { transaction_with_status : Mina_transaction.Transaction.t With_status.t
    ; state_hash : State_hash.t * State_body_hash.t
    ; statement : Transaction_snark.Statement.t
    ; init_stack : Pending_coinbase.Stack_versioned.t
    ; first_pass_ledger_witness : Mina_ledger.Sparse_ledger.t
    ; second_pass_ledger_witness : Mina_ledger.Sparse_ledger.t
    ; block_global_slot : Mina_numbers.Global_slot_since_genesis.t
    ; hash : Aux_hash.t
    }

  (** What a job's hash covers. Each block's staged ledger hash covers the
      hashes of its scan state's jobs, so changing this type's serialization is
      a hard fork. *)
  module Hash_input = struct
    type t =
      { transaction_with_status :
          Mina_transaction.Transaction.Stable.V4.t With_status.Stable.V2.t
      ; state_hash : State_hash.Stable.V1.t * State_body_hash.Stable.V1.t
      ; statement : Transaction_snark.Statement.Stable.V3.t
      ; init_stack : Pending_coinbase.Stack_versioned.Stable.V1.t
      ; first_pass_ledger_witness : Mina_ledger.Sparse_ledger.Stable.V4.t
      ; second_pass_ledger_witness : Mina_ledger.Sparse_ledger.Stable.V4.t
      ; block_global_slot : Mina_numbers.Global_slot_since_genesis.Stable.V1.t
      }
    [@@deriving bin_io_unversioned]

    let of_stable
        ({ transaction_with_status
         ; state_hash
         ; statement
         ; init_stack
         ; first_pass_ledger_witness
         ; second_pass_ledger_witness
         ; block_global_slot
         } :
          Stable.Latest.t ) : t =
      { transaction_with_status
      ; state_hash
      ; statement
      ; init_stack
      ; first_pass_ledger_witness
      ; second_pass_ledger_witness
      ; block_global_slot
      }
  end

  let hash (v : Stable.Latest.t) : Aux_hash.t =
    let h = Digestif.SHA256.init () in
    let h =
      Bin_prot.Writer.to_string Hash_input.bin_writer_t (Hash_input.of_stable v)
      |> Digestif.SHA256.feed_string h
    in
    Digestif.SHA256.get h |> Aux_hash.of_sha256

  let create
      ~(transaction_with_status : Mina_transaction.Transaction.t With_status.t)
      ~(state_hash : State_hash.t * State_body_hash.t)
      ~(statement : Transaction_snark.Statement.t)
      ~(init_stack : Pending_coinbase.Stack_versioned.t)
      ~(first_pass_ledger_witness : Mina_ledger.Sparse_ledger.t)
      ~(second_pass_ledger_witness : Mina_ledger.Sparse_ledger.t)
      ~(block_global_slot : Mina_numbers.Global_slot_since_genesis.t) : t =
    let (v : Stable.Latest.t) =
      { Stable.Latest.transaction_with_status =
          With_status.map transaction_with_status
            ~f:Mina_transaction.Transaction.read_all_proofs_from_disk
      ; Stable.Latest.state_hash
      ; statement
      ; init_stack
      ; first_pass_ledger_witness
      ; second_pass_ledger_witness
      ; block_global_slot
      }
    in
    { transaction_with_status
    ; state_hash
    ; statement
    ; init_stack
    ; first_pass_ledger_witness
    ; second_pass_ledger_witness
    ; block_global_slot
    ; hash = hash v
    }

  let write_all_proofs_to_disk ~signature_kind ~proof_cache_db
      ( { Stable.Latest.transaction_with_status
        ; state_hash
        ; statement
        ; init_stack
        ; first_pass_ledger_witness
        ; second_pass_ledger_witness
        ; block_global_slot
        } as v ) =
    { transaction_with_status =
        With_status.map transaction_with_status
          ~f:
            (Mina_transaction.Transaction.write_all_proofs_to_disk
               ~signature_kind ~proof_cache_db )
    ; state_hash
    ; statement
    ; init_stack
    ; first_pass_ledger_witness
    ; second_pass_ledger_witness
    ; block_global_slot
    ; hash = hash v
    }

  let read_all_proofs_from_disk
      { transaction_with_status
      ; state_hash
      ; statement
      ; init_stack
      ; first_pass_ledger_witness
      ; second_pass_ledger_witness
      ; block_global_slot
      ; _
      } =
    { Stable.Latest.transaction_with_status =
        With_status.map transaction_with_status
          ~f:Mina_transaction.Transaction.read_all_proofs_from_disk
    ; state_hash
    ; statement
    ; init_stack
    ; first_pass_ledger_witness
    ; second_pass_ledger_witness
    ; block_global_slot
    }
end

module Ledger_proof_with_hash = struct
  let hash (v : Ledger_proof.Stable.Latest.t) =
    let h = Digestif.SHA256.init () in
    let h =
      Binable.to_string (module Ledger_proof.Stable.Latest) v
      |> Digestif.SHA256.feed_string h
    in
    Digestif.SHA256.get h |> Aux_hash.of_sha256

  type t = (Ledger_proof.Cached.t, Aux_hash.t) With_hash.t

  (** Equal to [hash (Ledger_proof.Cached.read_proof_from_disk p)], but hashes
      the proof's serialization as stored in the cache instead of decoding and
      re-encoding it. This relies on the serialization of a
      [Proof_carrying_data.t] being that of its statement followed by that of
      its proof. *)
  let create : Ledger_proof.Cached.t -> t =
    let hash_data
        ({ Proof_carrying_data.data = statement; proof } : Ledger_proof.Cached.t)
        =
      let h = Digestif.SHA256.init () in
      let h =
        Binable.to_string
          (module Mina_state.Snarked_ledger_state.With_sok.Stable.Latest)
          statement
        |> Digestif.SHA256.feed_string h
      in
      let h =
        Proof_cache_tag.read_proof_bin_prot_from_disk proof
        |> Digestif.SHA256.feed_bigstring h
      in
      Digestif.SHA256.get h |> Aux_hash.of_sha256
    in
    fun p -> With_hash.of_data ~hash_data p
end

module Available_job = struct
  type t =
    ( Ledger_proof_with_hash.t
    , Transaction_with_witness.t )
    Parallel_scan.Available_job.t
end

module Space_partition = Parallel_scan.Space_partition
module Tree_metrics = Parallel_scan.Tree_metrics

module Job_view = struct
  type t = Transaction_snark.Statement.t Parallel_scan.Job_view.t
  [@@deriving sexp]

  let to_yojson ({ value; position } : t) : Yojson.Safe.t =
    let module R = struct
      type t =
        ( Frozen_ledger_hash.t
        , Pending_coinbase.Stack_versioned.t
        , Mina_state.Local_state.t
        , Fee_excess.t
        , Currency.Amount.t
        , Mina_numbers.Length.t )
        Mina_state.Registers.t
      [@@deriving to_yojson]
    end in
    let statement_to_yojson (s : Transaction_snark.Statement.t) =
      `Assoc
        [ ("Work_id", `Int (Transaction_snark.Statement.hash s))
        ; ("Source", R.to_yojson s.source)
        ; ("Target", R.to_yojson s.target)
        ]
    in
    let job_to_yojson =
      match value with
      | BEmpty ->
          `Assoc [ ("B", `List []) ]
      | MEmpty ->
          `Assoc [ ("M", `List []) ]
      | MPart x ->
          `Assoc [ ("M", `List [ statement_to_yojson x ]) ]
      | MFull (x, y, status) ->
          `Assoc
            [ ( "M"
              , `List
                  [ statement_to_yojson x
                  ; statement_to_yojson y
                  ; `Assoc
                      [ ( "Status"
                        , `String (Parallel_scan.Job_status.to_string status) )
                      ]
                  ] )
            ]
      | BFull (x, status) ->
          `Assoc
            [ ( "B"
              , `List
                  [ statement_to_yojson x
                  ; `Assoc
                      [ ( "Status"
                        , `String (Parallel_scan.Job_status.to_string status) )
                      ]
                  ] )
            ]
    in
    `List [ `Int position; job_to_yojson ]
end

type job = Available_job.t

let hash_generic :
    type a b.
       ledger_proof_hash:(a -> string)
    -> tx_witness_hash:(b -> string)
    -> (a, b) Parallel_scan.State.t
       * (b list * [ `Border_block_continued_in_the_next_tree of bool ])
    -> Staged_ledger_hash.Aux_hash.t =
 fun ~ledger_proof_hash ~tx_witness_hash
     (parallel_scan_state, previous_incomplete_zkapp_updates) ->
  let state_hash =
    Parallel_scan.State.hash parallel_scan_state ledger_proof_hash
      tx_witness_hash
  in
  let ( previous_incomplete_zkapp_updates
      , `Border_block_continued_in_the_next_tree continue_in_next_tree ) =
    previous_incomplete_zkapp_updates
  in
  let incomplete_updates =
    List.fold ~init:(Digestif.SHA256.init ()) previous_incomplete_zkapp_updates
      ~f:(fun h t -> Digestif.SHA256.feed_string h (tx_witness_hash t))
    |> Digestif.SHA256.get
  in
  let continue_in_next_tree =
    Digestif.SHA256.digest_string (Bool.to_string continue_in_next_tree)
  in
  [ state_hash; incomplete_updates; continue_in_next_tree ]
  |> List.fold ~init:(Digestif.SHA256.init ()) ~f:(fun h t ->
         Digestif.SHA256.feed_string h (Digestif.SHA256.to_raw_string t) )
  |> Digestif.SHA256.get |> Staged_ledger_hash.Aux_hash.of_sha256

(*Scan state and any zkapp updates that were applied to the to the most recent
   snarked ledger but are from the tree just before the tree corresponding to
   the snarked ledger*)
[%%versioned
module Stable = struct
  [@@@no_toplevel_latest_type]

  module V4 = struct
    type t =
      { scan_state :
          ( Ledger_proof.Stable.V3.t
          , Transaction_with_witness.Stable.V4.t )
          Parallel_scan.State.Stable.V2.t
      ; previous_incomplete_zkapp_updates :
          Transaction_with_witness.Stable.V4.t list
          * [ `Border_block_continued_in_the_next_tree of bool ]
      }

    let to_latest = Fn.id

    let hash (t : t) =
      hash_generic
        ~ledger_proof_hash:(fun (x : Ledger_proof.Stable.V3.t) ->
          Ledger_proof_with_hash.hash x )
        ~tx_witness_hash:(fun (x : Transaction_with_witness.Stable.V4.t) ->
          Transaction_with_witness.hash x )
        ( Parallel_scan.State.of_stable t.scan_state
        , t.previous_incomplete_zkapp_updates )
  end

  module V3 = struct
    type t =
      { scan_state :
          ( Ledger_proof.Stable.V2.t
          , Transaction_with_witness.Stable.V3.t )
          Parallel_scan.State.Stable.V1.t
      ; previous_incomplete_zkapp_updates :
          Transaction_with_witness.Stable.V3.t list
          * [ `Border_block_continued_in_the_next_tree of bool ]
      }

    let to_latest
        ({ scan_state; previous_incomplete_zkapp_updates = updates, continued } :
          t ) : Latest.t =
      { scan_state =
          Parallel_scan.State.Stable.V1.to_latest scan_state
          |> Parallel_scan.State.of_stable
          |> Parallel_scan.State.map ~f1:Ledger_proof.Stable.V2.to_latest
               ~f2:Transaction_with_witness.Stable.V3.to_latest
          |> Parallel_scan.State.to_stable
      ; previous_incomplete_zkapp_updates =
          ( List.map updates ~f:Transaction_with_witness.Stable.V3.to_latest
          , continued )
      }
  end
end]

type t =
  { scan_state :
      ( Ledger_proof_with_hash.t
      , Transaction_with_witness.t )
      Parallel_scan.State.t
  ; previous_incomplete_zkapp_updates :
      Transaction_with_witness.t list
      * [ `Border_block_continued_in_the_next_tree of bool ]
  }

let hash (t : t) =
  hash_generic
    ~ledger_proof_hash:(fun (x : Ledger_proof_with_hash.t) -> x.hash)
    ~tx_witness_hash:(fun (x : Transaction_with_witness.t) -> x.hash)
    (t.scan_state, t.previous_incomplete_zkapp_updates)

(**********Helpers*************)

let create_expected_statement ~constraint_constants
    ~(get_state : State_hash.t -> Mina_state.Protocol_state.value Or_error.t)
    ~connecting_merkle_root
    { Transaction_with_witness.transaction_with_status
    ; state_hash
    ; first_pass_ledger_witness
    ; second_pass_ledger_witness
    ; init_stack = pending_coinbase_before
    ; statement
    ; block_global_slot
    ; _
    } =
  let open Or_error.Let_syntax in
  let source_first_pass_merkle_root =
    Frozen_ledger_hash.of_ledger_hash
    @@ Sparse_ledger.merkle_root first_pass_ledger_witness
  in
  let source_second_pass_merkle_root =
    Frozen_ledger_hash.of_ledger_hash
    @@ Sparse_ledger.merkle_root second_pass_ledger_witness
  in
  let transaction = transaction_with_status.data in
  let%bind protocol_state = get_state (fst state_hash) in
  let state_view = Mina_state.Protocol_state.Body.view protocol_state.body in
  let empty_local_state = Mina_state.Local_state.empty () in
  let%bind ( target_first_pass_merkle_root
           , target_second_pass_merkle_root
           , supply_increase ) =
    let%bind first_pass_ledger_after_apply, partially_applied_transaction =
      Sparse_ledger.apply_transaction_first_pass ~constraint_constants
        ~global_slot:block_global_slot ~txn_state_view:state_view
        first_pass_ledger_witness transaction
    in
    let%bind second_pass_ledger_after_apply, applied_transaction =
      Sparse_ledger.apply_transaction_second_pass second_pass_ledger_witness
        partially_applied_transaction
    in
    let target_first_pass_merkle_root =
      Sparse_ledger.merkle_root first_pass_ledger_after_apply
      |> Frozen_ledger_hash.of_ledger_hash
    in
    let target_second_pass_merkle_root =
      Sparse_ledger.merkle_root second_pass_ledger_after_apply
      |> Frozen_ledger_hash.of_ledger_hash
    in
    let%map supply_increase =
      Mina_transaction_logic.Transaction_applied.supply_increase
        ~constraint_constants applied_transaction
    in
    ( target_first_pass_merkle_root
    , target_second_pass_merkle_root
    , supply_increase )
  in
  let pending_coinbase_after =
    let state_body_hash = snd state_hash in
    let pending_coinbase_with_state =
      Pending_coinbase.Stack.push_state state_body_hash block_global_slot
        pending_coinbase_before
    in
    match transaction with
    | Coinbase c ->
        let block : Pending_coinbase.Block_commitment.t =
          { height = statement.target.blockchain_snarked_up_to_height
          ; staged_ledger_hash =
              ( statement.target.ledger_after_coinbase
                :> Snark_params.Tick.Field.t )
          ; total_supply = statement.target.total_supply_after_coinbase
          }
        in
        Pending_coinbase.Stack.push_coinbase c ~block
          pending_coinbase_with_state
    | _ ->
        pending_coinbase_with_state
  in
  let%bind fee_excess = Transaction.fee_excess transaction in
  (*The excess and total currency this transaction starts from are part of the
    statement being checked; what has to follow from the witness is where it
    ends up.*)
  let source_fee_excess = statement.source.fee_excess in
  let%bind target_fee_excess =
    Fee_excess.combine source_fee_excess fee_excess
  in
  let source_total_currency = statement.source.total_currency in
  let%map target_total_currency =
    match
      Currency.Amount.add_signed_flagged source_total_currency supply_increase
    with
    | total, `Overflow false ->
        Ok total
    | _, `Overflow true ->
        Or_error.error_string "Total currency out of range"
  in
  (*A coinbase moves the recorded post-coinbase state on to where this
    transition ends; anything else carries it through.*)
  let source_ledger_after_coinbase = statement.source.ledger_after_coinbase in
  let source_total_supply_after_coinbase =
    statement.source.total_supply_after_coinbase
  in
  let is_coinbase =
    match transaction with
    | Mina_transaction.Transaction.Coinbase _ ->
        true
    | Command _ | Fee_transfer _ ->
        false
  in
  let target_ledger_after_coinbase =
    if is_coinbase then target_second_pass_merkle_root
    else source_ledger_after_coinbase
  in
  let target_total_supply_after_coinbase =
    if is_coinbase then target_total_currency
    else source_total_supply_after_coinbase
  in
  (*A coinbase records the height of the block it ends, which is one beyond
    the protocol state that block was built on; anything else carries the
    recorded height through.*)
  let source_blockchain_snarked_up_to_height =
    statement.source.blockchain_snarked_up_to_height
  in
  let target_blockchain_snarked_up_to_height =
    if is_coinbase then Mina_numbers.Length.succ state_view.blockchain_length
    else source_blockchain_snarked_up_to_height
  in
  { Transaction_snark.Statement.Poly.source =
      { first_pass_ledger = source_first_pass_merkle_root
      ; second_pass_ledger = source_second_pass_merkle_root
      ; pending_coinbase_stack = statement.source.pending_coinbase_stack
      ; local_state = empty_local_state
      ; fee_excess = source_fee_excess
      ; total_currency = source_total_currency
      ; ledger_after_coinbase = source_ledger_after_coinbase
      ; total_supply_after_coinbase = source_total_supply_after_coinbase
      ; blockchain_snarked_up_to_height = source_blockchain_snarked_up_to_height
      }
  ; target =
      { first_pass_ledger = target_first_pass_merkle_root
      ; second_pass_ledger = target_second_pass_merkle_root
      ; pending_coinbase_stack = pending_coinbase_after
      ; local_state = empty_local_state
      ; fee_excess = target_fee_excess
      ; total_currency = target_total_currency
      ; ledger_after_coinbase = target_ledger_after_coinbase
      ; total_supply_after_coinbase = target_total_supply_after_coinbase
      ; blockchain_snarked_up_to_height = target_blockchain_snarked_up_to_height
      }
  ; connecting_ledger_left = connecting_merkle_root
  ; connecting_ledger_right = connecting_merkle_root
  ; sok_digest = ()
  }

let total_proofs (works : Transaction_snark_work.t list) =
  List.sum (module Int) works ~f:(fun w -> One_or_two.length w.proofs)

(*************exposed functions*****************)

module Make_statement_scanner (Verifier : sig
  type t

  val verify :
       verifier:t
    -> Ledger_proof_with_hash.t list
    -> unit Or_error.t Deferred.Or_error.t
end) =
struct
  module Fold = Parallel_scan.State.Make_foldable (Deferred)

  module Timer = struct
    module Info = struct
      module Time_span = struct
        type t = Time.Span.t

        let to_yojson t = `Float (Time.Span.to_ms t)
      end

      type t =
        { total : Time_span.t
        ; count : int
        ; min : Time_span.t
        ; max : Time_span.t
        }
      [@@deriving to_yojson]

      let singleton time = { total = time; count = 1; max = time; min = time }

      let update (t : t) time =
        { total = Time.Span.( + ) t.total time
        ; count = t.count + 1
        ; min = Time.Span.min t.min time
        ; max = Time.Span.max t.max time
        }
    end

    type t = { table : Info.t String.Table.t; logger : Logger.t }

    let create ~logger () : t = { table = String.Table.create (); logger }

    let time (t : t) label f =
      let start = Time.now () in
      let x = f () in
      let elapsed = Time.(diff (now ()) start) in
      Hashtbl.update t.table label ~f:(function
        | None ->
            Info.singleton elapsed
        | Some acc ->
            Info.update acc elapsed ) ;
      x

    let log label (t : t) =
      [%log' debug t.logger]
        ~metadata:
          (List.map (Hashtbl.to_alist t.table) ~f:(fun (k, info) ->
               (k, Info.to_yojson info) ) )
        "%s timing" label
  end

  (*TODO: fold over the pending_coinbase tree and validate the statements?*)
  let scan_statement (type merge) ~constraint_constants ~logger
      ~merge_to_statement tree ~statement_check ~verify =
    let open Deferred.Or_error.Let_syntax in
    let timer = Timer.create ~logger () in
    let yield_occasionally =
      let f = Staged.unstage (Async.Scheduler.yield_every ~n:50) in
      fun () -> f () |> Deferred.map ~f:Or_error.return
    in
    let yield_always () =
      Async.Scheduler.yield () |> Deferred.map ~f:Or_error.return
    in
    let module Acc = struct
      type t = (Transaction_snark.Statement.t * merge list) option
    end in
    let write_error description =
      sprintf !"Staged_ledger.scan_statement: %s\n" description
    in
    let with_error ~f message =
      let result = f () in
      Deferred.Result.map_error result ~f:(fun e ->
          Error.createf !"%s: %{sexp:Error.t}" (write_error message) e )
    in
    let merge_acc ~proofs (acc : Acc.t) s2 : Acc.t Deferred.Or_error.t =
      Timer.time timer (sprintf "merge_acc:%s" __LOC__) (fun () ->
          with_error "Bad merge proof" ~f:(fun () ->
              match acc with
              | None ->
                  return (Some (s2, proofs))
              | Some (s1, ps) ->
                  let%bind merged_statement =
                    Deferred.return (Transaction_snark.Statement.merge s1 s2)
                  in
                  let%map () = yield_occasionally () in
                  Some (merged_statement, proofs @ ps) ) )
    in
    let merge_pc (acc : Transaction_snark.Statement.t option) s2 :
        Transaction_snark.Statement.t option Or_error.t =
      let open Or_error.Let_syntax in
      match acc with
      | None ->
          Ok (Some s2)
      | Some s1 ->
          let%map () =
            if
              Pending_coinbase.Stack.connected
                ~prev:(Some s1.source.pending_coinbase_stack)
                ~first:s1.target.pending_coinbase_stack
                ~second:s2.source.pending_coinbase_stack ()
            then return ()
            else
              Or_error.errorf
                !"Base merge proof: invalid pending coinbase transition s1: \
                  %{sexp: Transaction_snark.Statement.t} s2: %{sexp: \
                  Transaction_snark.Statement.t}"
                s1 s2
          in
          Some s2
    in
    let fold_step_a (acc_statement, acc_pc) job =
      match job with
      | Parallel_scan.Merge.Job.Part merge ->
          let statement = merge_to_statement merge in
          let%map acc_stmt =
            merge_acc ~proofs:[ merge ] acc_statement statement
          in
          (acc_stmt, acc_pc)
      | Empty | Full { status = Parallel_scan.Job_status.Done; _ } ->
          return (acc_statement, acc_pc)
      | Full { left; right; _ } ->
          let stmt1 = merge_to_statement left in
          let stmt2 = merge_to_statement right in
          let%bind merged_statement =
            Timer.time timer (sprintf "merge:%s" __LOC__) (fun () ->
                Deferred.return (Transaction_snark.Statement.merge stmt1 stmt2) )
          in
          let%map acc_stmt =
            merge_acc acc_statement merged_statement ~proofs:[ left; right ]
          in
          (acc_stmt, acc_pc)
    in
    let check_base (acc_statement, acc_pc)
        (transaction : Transaction_with_witness.t) =
      with_error "Bad base statement" ~f:(fun () ->
          let%bind expected_statement =
            match statement_check with
            | `Full get_state ->
                let%bind result =
                  Timer.time timer
                    (sprintf "create_expected_statement:%s" __LOC__) (fun () ->
                      Deferred.return
                        (create_expected_statement ~constraint_constants
                           ~get_state
                           ~connecting_merkle_root:
                             transaction.statement.connecting_ledger_left
                           transaction ) )
                in
                let%map () = yield_always () in
                result
            | `Partial ->
                return transaction.statement
          in
          let%bind () = yield_always () in
          if
            Transaction_snark.Statement.equal transaction.statement
              expected_statement
          then
            let%bind acc_stmt =
              merge_acc ~proofs:[] acc_statement transaction.statement
            in
            let%map acc_pc =
              merge_pc acc_pc transaction.statement |> Deferred.return
            in
            (acc_stmt, acc_pc)
          else
            Deferred.Or_error.error_string
              (sprintf
                 !"Bad base statement expected: \
                   %{sexp:Transaction_snark.Statement.t} got: \
                   %{sexp:Transaction_snark.Statement.t}"
                 transaction.statement expected_statement ) )
    in
    let fold_step_d (acc_statement, acc_pc) job =
      match job with
      | Parallel_scan.Base.Job.Empty ->
          return (acc_statement, acc_pc)
      | Full
          { status = Parallel_scan.Job_status.Done
          ; job = (transaction : Transaction_with_witness.t)
          ; _
          } ->
          let%map acc_pc =
            Deferred.return (merge_pc acc_pc transaction.statement)
          in
          (acc_statement, acc_pc)
      | Full { job = transaction; _ } ->
          check_base (acc_statement, acc_pc) transaction
    in
    let%bind.Deferred res =
      Fold.fold_chronological_until tree ~init:(None, None)
        ~f_merge:(fun acc job ->
          let open Container.Continue_or_stop in
          match%map.Deferred fold_step_a acc job with
          | Ok next ->
              Continue next
          | e ->
              Stop e )
        ~f_base:(fun acc job ->
          let open Container.Continue_or_stop in
          match%map.Deferred fold_step_d acc job with
          | Ok next ->
              Continue next
          | e ->
              Stop e )
        ~finish:return
    in
    Timer.log "scan_statement" timer ;
    match res with
    | Ok (None, _) ->
        Deferred.return (Error `Empty)
    | Ok (Some (res, proofs), _) -> (
        match%map.Deferred verify proofs with
        | Ok (Ok ()) ->
            Ok res
        | Ok (Error err) ->
            Error (`Error (Error.tag ~tag:"Verifier issue" err))
        | Error e ->
            Error (`Error e) )
    | Error e ->
        Deferred.return (Error (`Error e))

  let check_invariants_impl parallel_scan_state ~merge_to_statement
      ~constraint_constants ~logger ~statement_check ~verify ~error_prefix
      ~(last_proof_statement : Transaction_snark.Statement.t option)
      ~(registers_end :
         ( Frozen_ledger_hash.t
         , Pending_coinbase.Stack.t
         , Mina_state.Local_state.t
         , Fee_excess.t
         , Currency.Amount.t
         , _ )
         Mina_state.Registers.t ) =
    let clarify_error cond err =
      if not cond then Or_error.errorf "%s : %s" error_prefix err else Ok ()
    in
    let check_registers (reg1 : _ Mina_state.Registers.t)
        (reg2 : _ Mina_state.Registers.t) =
      let open Or_error.Let_syntax in
      let%map () =
        clarify_error
          (Frozen_ledger_hash.equal reg1.first_pass_ledger
             reg2.first_pass_ledger )
          "did not connect with snarked fee payment ledger hash"
      and () =
        clarify_error
          (Frozen_ledger_hash.equal reg1.second_pass_ledger
             reg2.second_pass_ledger )
          "did not connect with snarked parties ledger hash"
      and () =
        clarify_error
          (Pending_coinbase.Stack.connected ~first:reg1.pending_coinbase_stack
             ~second:reg2.pending_coinbase_stack () )
          "did not connect with pending-coinbase stack"
      and () =
        clarify_error
          (Mina_transaction_logic.Zkapp_command_logic.Local_state.Value.equal
             reg1.local_state reg2.local_state )
          "did not connect with local state"
      and () =
        clarify_error
          (Fee_excess.equal reg1.fee_excess reg2.fee_excess)
          "did not connect with fee excess"
      and () =
        clarify_error
          (Currency.Amount.equal reg1.total_currency reg2.total_currency)
          "did not connect with total currency"
      and () =
        clarify_error
          ( Frozen_ledger_hash.equal reg1.ledger_after_coinbase
              reg2.ledger_after_coinbase
          && Currency.Amount.equal reg1.total_supply_after_coinbase
               reg2.total_supply_after_coinbase )
          "did not connect with the post-coinbase state"
      in
      ()
    in
    match%map
      O1trace.sync_thread "validate_transaction_snark_scan_state" (fun () ->
          scan_statement parallel_scan_state ~constraint_constants ~logger
            ~statement_check ~verify ~merge_to_statement )
    with
    | Error (`Error e) ->
        Error e
    | Error `Empty ->
        Option.value_map ~default:(Ok ()) last_proof_statement
          ~f:(fun statement -> check_registers statement.target registers_end)
    | Ok
        ( { source
          ; target
          ; connecting_ledger_left = _
          ; connecting_ledger_right = _
          ; sok_digest = ()
          } as t ) ->
        let open Or_error.Let_syntax in
        let%map () =
          Option.value_map ~default:(Ok ()) last_proof_statement
            ~f:(fun statement ->
              Transaction_snark.Statement.merge statement t |> Or_error.ignore_m )
        and () = check_registers registers_end target
        and () =
          (*[check_registers] pins the excess the scan state ends with. The one
            it starts from is whatever the last emitted proof left behind,
            which the merge above pins; a block that spans the boundary leaves
            it non-zero, to be settled by the coinbase in the next chunk. With
            no proof emitted yet there is nothing to connect to, and the scan
            state starts settled.*)
          match last_proof_statement with
          | Some _ ->
              Ok ()
          | None ->
              clarify_error
                (Fee_excess.is_zero source.fee_excess)
                "nonzero fee excess"
        in
        ()

  let check_invariants (t : t) ~verifier =
    check_invariants_impl t.scan_state
      ~merge_to_statement:(fun (x : Ledger_proof_with_hash.t) ->
        Ledger_proof.Cached.statement x.data )
      ~verify:(Verifier.verify ~verifier)
end

let statement_of_job : job -> Transaction_snark.Statement.t option = function
  | Base { statement; _ } ->
      Some statement
  | Merge ({ data = p1; _ }, { data = p2; _ }) ->
      Transaction_snark.Statement.merge
        (Ledger_proof.Cached.statement p1)
        (Ledger_proof.Cached.statement p2)
      |> Result.ok

(* The transaction of a base job, for log summaries — read from the job's
   [transaction_with_status]. [None] for merge jobs, which have no transaction. *)
let job_transaction : job -> Mina_transaction.Transaction.t option = function
  | Base { transaction_with_status; _ } ->
      Some (With_status.data transaction_with_status)
  | Merge _ ->
      None

let create ~work_delay ~transaction_capacity_log_2 : t =
  let k = Int.pow 2 transaction_capacity_log_2 in
  { scan_state = Parallel_scan.empty ~delay:work_delay ~max_base_jobs:k
  ; previous_incomplete_zkapp_updates =
      ([], `Border_block_continued_in_the_next_tree false)
  }

let empty ~(constraint_constants : Genesis_constants.Constraint_constants.t) ()
    =
  create ~work_delay:constraint_constants.work_delay
    ~transaction_capacity_log_2:constraint_constants.transaction_capacity_log_2

let validate ~(constraint_constants : Genesis_constants.Constraint_constants.t)
    (t : Stable.Latest.t) =
  Parallel_scan.validate
    (Parallel_scan.State.of_stable t.scan_state)
    ~max_base_jobs:(Int.pow 2 constraint_constants.transaction_capacity_log_2)
    ~delay:constraint_constants.work_delay

module Transactions_ordered = struct
  module Poly = struct
    (** Represents sequence of transactions extracted from scan state
           when it emitted a proof, split into:

           * [first_pass] - transactions that went through first pass
           * [second_pass] - transactions that went through second pass and correspond
             to the current ledger proof (subset of first pass group)
           * [current_incomplete] - transactions that went through second pass and correspond
             to the the next ledger proof (subset of first pass group)
           * [previous_incomplete] - leftover from previous ledger proof emitted with
             the current ledger proof (not intersecting with other groups)
        *)
    type 'a t =
      { first_pass : 'a list
      ; second_pass : 'a list
      ; previous_incomplete : 'a list
      ; current_incomplete : 'a list
      }
    [@@deriving sexp, to_yojson]
  end

  type t = Transaction_with_witness.t Poly.t

  let fold (t : 'a Poly.t) ~f ~init =
    let init = List.fold ~init t.first_pass ~f in
    let init = List.fold ~init t.previous_incomplete ~f in
    let init = List.fold ~init t.second_pass ~f in
    List.fold ~init t.current_incomplete ~f

  let first_and_second_pass_transactions_per_tree ~previous_incomplete
      (txns_per_tree : Transaction_with_witness.t list) =
    let complete_and_incomplete_transactions = function
      | [] ->
          None
      | (h : Transaction_with_witness.t) :: _ as txns_with_witnesses ->
          let target_first_pass_ledger = h.statement.source.first_pass_ledger in
          let first_pass_txns, second_pass_txns, target_first_pass_ledger =
            let first_pass_txns, second_pass_txns, target_first_pass_ledger =
              List.fold ~init:([], [], target_first_pass_ledger)
                txns_with_witnesses
                ~f:(fun
                     (first_pass_txns, second_pass_txns, _old_root)
                     (txn_with_witness : Transaction_with_witness.t)
                   ->
                  let txn = txn_with_witness.transaction_with_status.data in
                  let target_first_pass_ledger =
                    txn_with_witness.statement.target.first_pass_ledger
                  in
                  match txn with
                  | Transaction.Coinbase _
                  | Fee_transfer _
                  | Command (User_command.Signed_command _) ->
                      ( txn_with_witness :: first_pass_txns
                      , second_pass_txns
                      , target_first_pass_ledger )
                  | Command (Zkapp_command _) ->
                      ( txn_with_witness :: first_pass_txns
                      , txn_with_witness :: second_pass_txns
                      , target_first_pass_ledger ) )
            in
            ( List.rev first_pass_txns
            , List.rev second_pass_txns
            , target_first_pass_ledger )
          in
          let second_pass_txns, incomplete_txns =
            match List.hd second_pass_txns with
            | None ->
                ([], [])
            | Some txn_with_witness ->
                if
                  Frozen_ledger_hash.equal
                    txn_with_witness.statement.source.second_pass_ledger
                    target_first_pass_ledger
                then
                  (*second pass completed in the same tree*)
                  (second_pass_txns, [])
                else ([], second_pass_txns)
          in
          let previous_incomplete =
            match previous_incomplete with
            | [] ->
                []
            | (t : Transaction_with_witness.t) :: _ ->
                if State_hash.equal (fst t.state_hash) (fst h.state_hash) then
                  (*same block*)
                  previous_incomplete
                else []
          in
          Some
            { Poly.first_pass = first_pass_txns
            ; second_pass = second_pass_txns
            ; current_incomplete = incomplete_txns
            ; previous_incomplete
            }
    in
    let txns_by_block (txns_per_tree : Transaction_with_witness.t list) =
      List.group txns_per_tree ~break:(fun t1 t2 ->
          State_hash.equal (fst t1.state_hash) (fst t2.state_hash) |> not )
    in
    List.filter_map ~f:complete_and_incomplete_transactions
      (txns_by_block txns_per_tree)

  let first_and_second_pass_transactions_per_forest scan_state_txns
      ~previous_incomplete =
    List.map scan_state_txns
      ~f:(first_and_second_pass_transactions_per_tree ~previous_incomplete)
end

let extract_txn_and_global_slot (txn_with_witness : Transaction_with_witness.t)
    =
  let txn = txn_with_witness.transaction_with_status in
  let state_hash = fst txn_with_witness.state_hash in
  let global_slot = txn_with_witness.block_global_slot in
  (txn, state_hash, global_slot)

let latest_ledger_proof t =
  let%map.Option { data = proof; _ }, _ =
    Parallel_scan.last_emitted_value t.scan_state
  in
  proof

let latest_ledger_proof_and_txs' t =
  let open Option.Let_syntax in
  let%map proof, txns_with_witnesses =
    Parallel_scan.last_emitted_value t.scan_state
  in
  let ( previous_incomplete
      , `Border_block_continued_in_the_next_tree continued_in_next_tree ) =
    t.previous_incomplete_zkapp_updates
  in
  let txns =
    if continued_in_next_tree then
      Transactions_ordered.first_and_second_pass_transactions_per_tree
        txns_with_witnesses ~previous_incomplete
    else
      let txns =
        Transactions_ordered.first_and_second_pass_transactions_per_tree
          txns_with_witnesses ~previous_incomplete:[]
      in
      if List.is_empty previous_incomplete then txns
      else
        { Transactions_ordered.Poly.first_pass = []
        ; second_pass = []
        ; previous_incomplete
        ; current_incomplete = []
        }
        :: txns
  in
  (proof, txns)

(*A block's coinbase is its last transaction, so a block that contains one is
  wholly within the range being replayed. The ledger recorded as of the latest
  coinbase is therefore the ledger after the last such block, and the trailing
  transactions of a block the range cuts in half are not part of it. They are
  replayed on the next round, when they arrive as that round's previous
  incomplete transactions.*)
let block_contains_coinbase (block : _ Transactions_ordered.Poly.t) =
  List.exists block.first_pass ~f:(fun (txn : Transaction_with_witness.t) ->
      match txn.transaction_with_status.data with
      | Mina_transaction.Transaction.Coinbase _ ->
          true
      | _ ->
          false )

let up_to_last_coinbase ordered_txns =
  List.rev ordered_txns
  |> List.drop_while ~f:(fun block -> not (block_contains_coinbase block))
  |> List.rev

let after_last_coinbase ordered_txns =
  List.rev ordered_txns
  |> List.take_while ~f:(fun block -> not (block_contains_coinbase block))
  |> List.rev

(*What a range leaves outstanding relative to the ledger as of its latest
  coinbase is the blocks after that coinbase, which it covers but does not
  finalise. The last block it does finalise has both of its passes applied by
  the range's replay, so nothing of that block is outstanding.*)
let outstanding_after_last_coinbase txns_per_block =
  match after_last_coinbase txns_per_block with
  | [] ->
      ([], `Border_block_continued_in_the_next_tree false)
  | unfinalised ->
      ( List.concat_map unfinalised ~f:(fun block ->
            block.Transactions_ordered.Poly.first_pass )
      , `Border_block_continued_in_the_next_tree true )

let incomplete_txns_from_recent_proof_tree t =
  let open Option.Let_syntax in
  let%map proof, txns_per_block = latest_ledger_proof_and_txs' t in
  (proof, outstanding_after_last_coinbase txns_per_block)

(** The registers that the scan state currently ends at: the target of the most
    recently enqueued transaction, or of the last emitted proof if nothing is
    pending. New base statements have to chain from these. *)
let latest_target_registers t =
  let pending =
    Parallel_scan.pending_data t.scan_state
    |> List.filter ~f:(Fn.non List.is_empty)
  in
  match List.last pending with
  | Some txns ->
      Option.map (List.last txns) ~f:(fun (txn : Transaction_with_witness.t) ->
          txn.statement.target )
  | None ->
      Option.map (latest_ledger_proof t) ~f:(fun p ->
          (Ledger_proof.Cached.statement p).target )

let staged_transactions t =
  let ( previous_incomplete
      , `Border_block_continued_in_the_next_tree continued_in_next_tree ) =
    Option.value_map
      ~default:([], `Border_block_continued_in_the_next_tree false)
      (incomplete_txns_from_recent_proof_tree t)
      ~f:snd
  in
  let txns =
    if continued_in_next_tree then
      Transactions_ordered.first_and_second_pass_transactions_per_forest
        (Parallel_scan.pending_data t.scan_state)
        ~previous_incomplete
    else
      let txns =
        Transactions_ordered.first_and_second_pass_transactions_per_forest
          (Parallel_scan.pending_data t.scan_state)
          ~previous_incomplete:[]
      in
      if List.is_empty previous_incomplete then txns
      else
        [ { Transactions_ordered.Poly.first_pass = []
          ; second_pass = []
          ; previous_incomplete
          ; current_incomplete = []
          }
        ]
        :: txns
  in
  List.concat txns

(** The pending transactions grouped by block, oldest first. If the last emitted
    proof covers only part of a block, the whole of that block is included. *)
let pending_blocks t : Transaction_with_witness.t list list =
  let partly_proven =
    Option.value_map (incomplete_txns_from_recent_proof_tree t) ~default:[]
      ~f:(fun (_, (txns, _)) -> txns)
  in
  partly_proven @ List.concat (Parallel_scan.pending_data t.scan_state)
  |> List.group ~break:(fun (t1 : Transaction_with_witness.t) t2 ->
         not (State_hash.equal (fst t1.state_hash) (fst t2.state_hash)) )

let map_in_order_or_error list ~f =
  List.fold_result list ~init:[] ~f:(fun acc x ->
      let%map.Or_error y = f x in
      y :: acc )
  |> Or_error.map ~f:List.rev

let replay_block_witnesses ~constraint_constants ~signature_kind
    ~get_protocol_state ledger (block : Transaction_with_witness.t list) =
  let open Or_error.Let_syntax in
  let witness (job : Transaction_with_witness.t) ~source =
    let%map () =
      if Ledger_hash.equal source (Ledger.merkle_root ledger) then Ok ()
      else Or_error.error_string "Replayed ledger doesn't match the statement"
    in
    Sparse_ledger.of_ledger_subset_exn ledger
      (Transaction.accounts_referenced job.transaction_with_status.data)
  in
  let%bind after_first_pass =
    map_in_order_or_error block ~f:(fun job ->
        let%bind first_pass =
          witness job ~source:job.statement.source.first_pass_ledger
        in
        let%bind protocol_state = get_protocol_state (fst job.state_hash) in
        let%map partially_applied =
          Ledger.apply_transaction_first_pass ~signature_kind
            ~constraint_constants ~global_slot:job.block_global_slot
            ~txn_state_view:
              ( Mina_state.Protocol_state.body protocol_state
              |> Mina_state.Protocol_state.Body.view )
            ledger job.transaction_with_status.data
        in
        (job, first_pass, partially_applied) )
  in
  map_in_order_or_error after_first_pass
    ~f:(fun (job, first_pass, partially_applied) ->
      let%bind second_pass =
        witness job ~source:job.statement.source.second_pass_ledger
      in
      let%map (_ : Mina_transaction_logic.Transaction_applied.t) =
        Ledger.apply_transaction_second_pass ledger partially_applied
      in
      (job, { Ledger_witness.first_pass; second_pass }) )

let replay_witnesses ~constraint_constants ~signature_kind ~get_protocol_state
    ~find_ledger t (job : Transaction_with_witness.t) =
  let open Or_error.Let_syntax in
  let is_block_of_job block =
    State_hash.equal
      (fst (List.hd_exn block).Transaction_with_witness.state_hash)
      (fst job.state_hash)
  in
  let rec find_start later = function
    | [] ->
        Or_error.error_string "No ledger to replay the transaction from"
    | block :: earlier -> (
        let blocks = block :: later in
        match
          find_ledger
            (List.hd_exn block).Transaction_with_witness.statement.source
              .ledger_after_coinbase
        with
        | Some ledger ->
            Ok (ledger, blocks)
        | None ->
            find_start blocks earlier )
  in
  let%bind ledger, blocks =
    List.rev (pending_blocks t)
    |> List.drop_while ~f:(Fn.non is_block_of_job)
    |> find_start []
  in
  let scratch =
    Ledger.register_mask ledger
      (Ledger.Mask.create ~depth:(Ledger.depth ledger) ())
  in
  Exn.protect
    ~f:(fun () ->
      map_in_order_or_error blocks
        ~f:
          (replay_block_witnesses ~constraint_constants ~signature_kind
             ~get_protocol_state scratch )
      >>| List.concat )
    ~finally:(fun () ->
      ignore
        ( Ledger.unregister_mask_exn ~loc:__LOC__ scratch
          : Ledger.unattached_mask ) )

(* written in continuation passing style so that implementation can be used both sync and async *)
let apply_ordered_txns_stepwise ?(stop_at_last_coinbase = false) ordered_txns
    ~ledger ~get_protocol_state ~apply_first_pass ~apply_second_pass =
  let open Or_error.Let_syntax in
  let module Previous_incomplete_txns = struct
    type t =
      | Unapplied of Transaction_with_witness.t list
      | Partially_applied of
          (Transaction_status.t * Ledger.Transaction_partially_applied.t) list
  end in
  let apply ~apply ~ledger t state_hash block_global_slot =
    match get_protocol_state state_hash with
    | Ok state ->
        let txn_state_view =
          Mina_state.Protocol_state.body state
          |> Mina_state.Protocol_state.Body.view
        in
        apply ~global_slot:block_global_slot ~txn_state_view ledger t
    | Error e ->
        Or_error.errorf
          !"Coudln't find protocol state with hash %s: %s"
          (State_hash.to_base58_check state_hash)
          (Error.to_string_hum e)
  in
  let rec apply_txns_first_pass ?(acc = []) ~k txns =
    match txns with
    | [] ->
        k (`First_pass_ledger_hash (Ledger.merkle_root ledger)) (List.rev acc)
    | txn :: txns' ->
        let transaction, state_hash, block_global_slot =
          extract_txn_and_global_slot txn
        in
        let expected_status = transaction.status in
        let%map partially_applied_txn =
          apply ~apply:apply_first_pass ~ledger transaction.data state_hash
            block_global_slot
        in
        `Continue
          (fun () ->
            apply_txns_first_pass
              ~acc:((expected_status, partially_applied_txn) :: acc)
              ~k txns' )
  in
  let rec apply_txns_second_pass ~k partially_applied_txns =
    match partially_applied_txns with
    | [] ->
        k ()
    | (expected_status, partially_applied_txn) :: partially_applied_txns' ->
        let%bind res = apply_second_pass ledger partially_applied_txn in
        let status = Ledger.status_of_applied res in
        if Transaction_status.equal expected_status status then
          Ok
            (`Continue
              (fun () -> apply_txns_second_pass ~k partially_applied_txns') )
        else
          Or_error.errorf
            !"Transaction produced unxpected application status. Expected \
              status:%{sexp:Transaction_status.t} \
              Got:%{sexp:Transaction_status.t} Transaction:%{sexp: \
              Transaction.t}"
            expected_status status
            (Ledger.Transaction_partially_applied.command partially_applied_txn)
  in
  let apply_previous_incomplete_txns ~k (txns : Previous_incomplete_txns.t) =
    (*Previous incomplete transactions are the earlier part of a block that the
      previous ledger proof's range cut in half. The ledger this replay starts
      from is the one recorded as of a coinbase, and a coinbase is a block's
      last transaction, so that ledger is from before the whole of the split
      block: these transactions are unapplied here, not half-applied, and they
      go through both passes against the ledger itself.*)
    match txns with
    | Unapplied txns ->
        apply_txns_first_pass txns
          ~k:(fun (`First_pass_ledger_hash _) partially_applied_txns ->
            apply_txns_second_pass partially_applied_txns ~k )
    | Partially_applied partially_applied_txns ->
        (*Reached part way through this replay, where the partially applied
          state is in hand rather than needing to be rebuilt.*)
        apply_txns_second_pass partially_applied_txns ~k
  in
  let rec apply_txns (previous_incomplete : Previous_incomplete_txns.t)
      (ordered_txns : _ Transactions_ordered.Poly.t list)
      ~first_pass_ledger_hash ~signature_kind =
    match ordered_txns with
    | [] ->
        apply_previous_incomplete_txns
          ~k:(fun () -> Ok (`Complete first_pass_ledger_hash))
          previous_incomplete
    | txns_per_block :: ordered_txns' ->
        let previous_not_empty =
          match previous_incomplete with
          | Unapplied txns ->
              not (List.is_empty txns)
          | Partially_applied txns ->
              not (List.is_empty txns)
        in
        (*An unapplied previous-incomplete set is the earlier part of a block
          that the previous proof's range cut in half, and the ledger this
          replay starts from predates all of it. So it is the leading part of
          this block's first pass rather than something to apply afterwards:
          the rest of the block, in this tree, has to be applied on top of it.

          A partially applied set was produced by this replay, and its second
          pass still follows the first pass of the rest of its block.*)
        let leading, previous_incomplete =
          match previous_incomplete with
          | Unapplied txns ->
              (txns, Previous_incomplete_txns.Unapplied [])
          | Partially_applied _ as partially_applied ->
              ([], partially_applied)
        in
        (*Apply first pass of a blocks transactions either new or continued from previous tree*)
        apply_txns_first_pass (leading @ txns_per_block.first_pass)
          ~k:(fun first_pass_ledger_hash partially_applied_txns ->
            (*Apply second pass of previous tree's transactions, if any*)
            apply_previous_incomplete_txns previous_incomplete ~k:(fun () ->
                let block_first_pass_ends_here =
                  (*A block carried over from the previous tree can have its
                    second pass once its first pass is complete, which is where
                    its coinbase is: a coinbase is a block's last transaction.*)
                  previous_not_empty && block_contains_coinbase txns_per_block
                in
                let do_second_pass =
                  (*if transactions completed in the same tree; do second pass now*)
                  (not (List.is_empty txns_per_block.second_pass))
                  || block_first_pass_ends_here
                in
                if do_second_pass then
                  apply_txns_second_pass partially_applied_txns ~k:(fun () ->
                      apply_txns (Unapplied []) ordered_txns'
                        ~first_pass_ledger_hash ~signature_kind )
                else
                  (*Transactions not completed in this tree, so second pass after first pass of remaining transactions for the same block in the next tree*)
                  apply_txns (Partially_applied partially_applied_txns)
                    ordered_txns' ~first_pass_ledger_hash ~signature_kind ) )
  in
  let ordered_txns =
    if stop_at_last_coinbase then up_to_last_coinbase ordered_txns
    else ordered_txns
  in
  let previous_incomplete =
    Option.value_map (List.hd ordered_txns)
      ~default:(Previous_incomplete_txns.Unapplied [])
      ~f:(fun (first_block : Transactions_ordered.t) ->
        Unapplied first_block.previous_incomplete )
  in
  (*Assuming this function is called on snarked ledger and snarked ledger is the
    first pass ledger*)
  let first_pass_ledger_hash =
    `First_pass_ledger_hash (Ledger.merkle_root ledger)
  in
  apply_txns previous_incomplete ordered_txns ~first_pass_ledger_hash

let apply_ordered_txns_async ?stop_at_last_coinbase ordered_txns
    ?(async_batch_size = 10) ~ledger ~get_protocol_state ~apply_first_pass
    ~apply_second_pass ~signature_kind =
  let open Deferred.Result.Let_syntax in
  let yield =
    let f = Staged.unstage (Scheduler.yield_every ~n:async_batch_size) in
    fun () -> f () |> Deferred.map ~f:Result.return
  in
  let rec run result =
    let%bind () = yield () in
    match result with
    | Ok (`Continue k) ->
        run (k ())
    | Ok (`Complete x) ->
        return x
    | Error err ->
        Deferred.return (Error err)
  in
  run
  @@ apply_ordered_txns_stepwise ?stop_at_last_coinbase ordered_txns ~ledger
       ~get_protocol_state ~apply_first_pass ~apply_second_pass ~signature_kind

let get_snarked_ledger_async ?async_batch_size ~ledger ~get_protocol_state
    ~apply_first_pass ~apply_second_pass ~signature_kind t =
  match latest_ledger_proof_and_txs' t with
  | None ->
      Deferred.Or_error.errorf "No transactions found"
  | Some (_, txns_per_block) ->
      apply_ordered_txns_async ~stop_at_last_coinbase:true txns_per_block
        ?async_batch_size ~ledger ~get_protocol_state ~apply_first_pass
        ~apply_second_pass ~signature_kind
      |> Deferred.Or_error.ignore_m

let get_staged_ledger_async ?async_batch_size ~ledger ~get_protocol_state
    ~apply_first_pass ~apply_second_pass ~signature_kind t =
  let staged_transactions_with_state_hash = staged_transactions t in
  apply_ordered_txns_async staged_transactions_with_state_hash ?async_batch_size
    ~ledger ~get_protocol_state ~apply_first_pass ~apply_second_pass
    ~signature_kind

let get_staged_ledger_in_layers_async ?(async_batch_size = 10) ~ledger
    ~end_layer ~get_protocol_state ~apply_first_pass ~apply_second_pass
    ~signature_kind t =
  let open Deferred.Or_error.Let_syntax in
  let trees = Parallel_scan.pending_data t.scan_state in
  let completed_trees, current_tree =
    if Parallel_scan.next_on_new_tree t.scan_state then (trees, [])
    else
      match List.drop_last trees with
      | None ->
          ([], [])
      | Some completed_trees ->
          (completed_trees, List.last_exn trees)
  in
  let txns_per_block
      ( previous_incomplete
      , `Border_block_continued_in_the_next_tree continued_in_next_tree ) tree =
    if continued_in_next_tree then
      Transactions_ordered.first_and_second_pass_transactions_per_tree tree
        ~previous_incomplete
    else
      let txns =
        Transactions_ordered.first_and_second_pass_transactions_per_tree tree
          ~previous_incomplete:[]
      in
      if List.is_empty previous_incomplete then txns
      else
        { Transactions_ordered.Poly.first_pass = []
        ; second_pass = []
        ; previous_incomplete
        ; current_incomplete = []
        }
        :: txns
  in
  let apply ?stop_at_last_coinbase txns_per_block ledger =
    apply_ordered_txns_async ?stop_at_last_coinbase txns_per_block
      ~async_batch_size ~ledger ~get_protocol_state ~apply_first_pass
      ~apply_second_pass ~signature_kind
  in
  let%bind ledger, incomplete, last_first_pass_ledger_hash =
    Deferred.Or_error.List.fold
      (List.filter completed_trees ~f:(Fn.non List.is_empty))
      ~init:
        ( ledger
        , Option.value_map
            ~default:([], `Border_block_continued_in_the_next_tree false)
            (incomplete_txns_from_recent_proof_tree t)
            ~f:snd
        , None )
      ~f:(fun (ledger, incomplete, _) tree ->
        let txns_per_block = txns_per_block incomplete tree in
        let%bind first_pass_ledger_hash =
          apply ~stop_at_last_coinbase:true txns_per_block ledger
        in
        let hash = Ledger.merkle_root ledger in
        let expected =
          (List.last_exn tree).Transaction_with_witness.statement.target
            .ledger_after_coinbase
        in
        let%map () =
          Deferred.return
            (Result.ok_if_true
               (Frozen_ledger_hash.equal
                  (Frozen_ledger_hash.of_ledger_hash hash)
                  expected )
               ~error:
                 (Error.create
                    "A snarked ledger doesn't have the hash its tree's proof \
                     targets"
                    (hash, expected)
                    [%sexp_of: Ledger_hash.t * Frozen_ledger_hash.t] ) )
        in
        ( end_layer ()
        , outstanding_after_last_coinbase txns_per_block
        , Some first_pass_ledger_hash ) )
  in
  (*With nothing pending past the last complete tree, that tree's last block
    is the last one applied, and the first pass ledger is where its first
    pass ended, before its second pass.*)
  match
    (txns_per_block incomplete current_tree, last_first_pass_ledger_hash)
  with
  | [], Some first_pass_ledger_hash ->
      return first_pass_ledger_hash
  | txns_per_block, _ ->
      apply txns_per_block ledger

let free_space t = Parallel_scan.free_space t.scan_state

(*This needs to be grouped like in work_to_do function. Group of two jobs per list and not group of two jobs after concatenating the lists*)
let all_jobs t = Parallel_scan.all_jobs t.scan_state

let max_trees t = Parallel_scan.max_trees t.scan_state

let next_on_new_tree t = Parallel_scan.next_on_new_tree t.scan_state

let completes_tree t ~parent_state_hash =
  let of_block (txn : Transaction_with_witness.t) =
    State_hash.equal (fst txn.state_hash) parent_state_hash
  in
  let trees = Parallel_scan.pending_data t.scan_state in
  match List.findi trees ~f:(fun _ tree -> List.exists tree ~f:of_block) with
  | None ->
      false
  | Some (index, _) ->
      index < List.length trees - 1 || next_on_new_tree t

let partition_if_overflowing t =
  let bundle_count work_count = (work_count + 1) / 2 in
  let { Space_partition.first = slots, job_count; second } =
    Parallel_scan.partition_if_overflowing t.scan_state
  in
  { Space_partition.first = (slots, bundle_count job_count)
  ; second =
      Option.map second ~f:(fun (slots, job_count) ->
          (slots, bundle_count job_count) )
  }

let snark_job_list_json t =
  let all_jobs : Job_view.t list list =
    let fa (a : Ledger_proof_with_hash.t) =
      Ledger_proof.Cached.statement a.data
    in
    let fd (d : Transaction_with_witness.t) = d.statement in
    Parallel_scan.view_jobs_with_position t.scan_state fa fd
  in
  Yojson.Safe.to_string
    (`List
      (List.map all_jobs ~f:(fun tree ->
           `List (List.map tree ~f:Job_view.to_yojson) ) ) )

(*Always the same pairing of jobs*)
let all_work_statements_exn t : Transaction_snark_work.Statement.t list =
  let work_seqs = all_jobs t in
  List.concat_map work_seqs ~f:(fun work_seq ->
      One_or_two.group_list
        (List.map work_seq ~f:(fun job ->
             match statement_of_job job with
             | None ->
                 assert false
             | Some stmt ->
                 stmt ) ) )

let required_work_pairs t ~slots =
  let work_list = Parallel_scan.jobs_for_slots t.scan_state ~slots in
  List.concat_map work_list ~f:(fun works -> One_or_two.group_list works)

let k_work_pairs_for_new_diff t ~k =
  let work_list = Parallel_scan.jobs_for_next_update t.scan_state in
  List.(
    take (concat_map work_list ~f:(fun works -> One_or_two.group_list works)) k)

(*Always the same pairing of jobs*)
let work_statements_for_new_diff t : Transaction_snark_work.Statement.t list =
  let work_list = Parallel_scan.jobs_for_next_update t.scan_state in
  List.concat_map work_list ~f:(fun work_seq ->
      One_or_two.group_list
        (List.map work_seq ~f:(fun job ->
             match statement_of_job job with
             | None ->
                 assert false
             | Some stmt ->
                 stmt ) ) )

let single_spec_of_job ~get_state :
    job -> Snark_work_lib.Spec.Single.t Or_error.t = function
  | Parallel_scan.Available_job.Base
      { transaction_with_status
      ; statement
      ; state_hash
      ; first_pass_ledger_witness
      ; second_pass_ledger_witness
      ; init_stack
      ; block_global_slot
      ; _
      } ->
      let%map.Or_error witness =
        let { With_status.data = transaction; status } =
          transaction_with_status
        in
        let%map.Or_error protocol_state_body =
          get_state (fst state_hash)
          |> Or_error.map ~f:Mina_state.Protocol_state.body
        in
        { Transaction_witness.first_pass_ledger = first_pass_ledger_witness
        ; second_pass_ledger = second_pass_ledger_witness
        ; transaction
        ; protocol_state_body
        ; init_stack
        ; status
        ; block_global_slot
        }
      in
      Snark_work_lib.Work.Single.Spec.Transition (statement, witness)
  | Merge ({ data = p1; _ }, { data = p2; _ }) ->
      let%map.Or_error merged =
        Transaction_snark.Statement.merge
          (Ledger_proof.Cached.statement p1)
          (Ledger_proof.Cached.statement p2)
      in
      Snark_work_lib.Work.Single.Spec.Merge (merged, p1, p2)

let single_spec_one_or_twos_rev_of_job_list ~get_state jobs =
  List.fold_result ~init:[] (One_or_two.group_list jobs) ~f:(fun acc' pair ->
      let%map.Or_error spec =
        One_or_two.Or_error.map ~f:(single_spec_of_job ~get_state) pair
      in
      spec :: acc' )

(* The pending work as raw jobs, grouped into proof bundles. Work selection (and
   the snark pool) deal only in each job's statement (via [statement_of_job]);
   the proving spec — which carries the transaction witness — is a separate,
   prove-time concern built per job with [single_spec_of_job]. Same
   grouping/order as [all_work_pairs], so the two line up by statement. *)
let all_work_jobs t : Available_job.t One_or_two.t list =
  List.concat_map (all_jobs t) ~f:One_or_two.group_list

let all_work_pairs t
    ~(get_state : State_hash.t -> Mina_state.Protocol_state.value Or_error.t) :
    Snark_work_lib.Spec.Single.t One_or_two.t list Or_error.t =
  let all_jobs = all_jobs t in
  List.fold_until all_jobs ~init:[]
    ~finish:(fun lst -> Ok lst)
    ~f:(fun acc jobs ->
      let specs_list =
        single_spec_one_or_twos_rev_of_job_list ~get_state jobs
      in
      match specs_list with
      | Ok list ->
          Continue (acc @ List.rev list)
      | Error e ->
          Stop (Error e) )

let tree_metrics t = Parallel_scan.metrics t.scan_state

let update_metrics t =
  Or_error.try_with (fun () ->
      List.iteri (tree_metrics t)
        ~f:(fun
             i
             { Tree_metrics.available_space; base_jobs_todo; merge_jobs_todo }
           ->
          let name = sprintf "tree%d" i in
          Mina_metrics.(
            Gauge.set (Scan_state_metrics.scan_state_available_space ~name))
            (Int.to_float available_space) ;
          Mina_metrics.(
            Gauge.set (Scan_state_metrics.scan_state_base_snarks ~name))
            (Int.to_float base_jobs_todo) ;
          Mina_metrics.(
            Gauge.set (Scan_state_metrics.scan_state_merge_snarks ~name))
            (Int.to_float merge_jobs_todo) ) )

let fill_work_and_enqueue_transactions t ~logger transactions work =
  let open Or_error.Let_syntax in
  let deconstruct_work (w : Transaction_snark_work.t) :
      Ledger_proof_with_hash.t list =
    One_or_two.map ~f:Ledger_proof_with_hash.create
      (Transaction_snark_work.proofs w)
    |> One_or_two.to_list
  in
  (*get incomplete transactions from previous proof which will be completed in
     the new proof, if there's one*)
  let old_proof_and_incomplete_zkapp_updates =
    incomplete_txns_from_recent_proof_tree t
  in
  let work_list = List.concat_map ~f:deconstruct_work work in
  let%bind proof_opt, updated_scan_state =
    Parallel_scan.update t.scan_state ~completed_jobs:work_list
      ~data:transactions
  in
  [%log internal] "@metadata"
    ~metadata:
      [ ("scan_state_added_works", `Int (List.length work))
      ; ("total_proofs", `Int (total_proofs work))
      ; ("merge_jobs_created", `Int (List.length work_list))
      ; ("emitted_proof", `Bool (Option.is_some proof_opt))
      ] ;
  let%map result_opt, scan_state' =
    Option.value_map
      ~default:
        (Ok
           ( None
           , { scan_state = updated_scan_state
             ; previous_incomplete_zkapp_updates =
                 t.previous_incomplete_zkapp_updates
             } ) )
      proof_opt
      ~f:(fun ({ data = proof; _ }, _txns_with_witnesses) ->
        let curr_stmt = Ledger_proof.Cached.statement proof in
        let prev_stmt, incomplete_zkapp_updates_from_old_proof =
          Option.value_map
            ~default:
              (curr_stmt, ([], `Border_block_continued_in_the_next_tree false))
            old_proof_and_incomplete_zkapp_updates
            ~f:(fun ({ data = p'; _ }, incomplete_zkapp_updates_from_old_proof) ->
              ( Ledger_proof.Cached.statement p'
              , incomplete_zkapp_updates_from_old_proof ) )
        in
        (*prev_target is connected to curr_source- Order of the arguments is
          important here*)
        let stmts_connect =
          if Transaction_snark.Statement.equal prev_stmt curr_stmt then Ok ()
          else
            Transaction_snark.Statement.merge prev_stmt curr_stmt
            |> Or_error.ignore_m
        in
        match stmts_connect with
        | Ok () ->
            let scan_state' =
              { scan_state = updated_scan_state
              ; previous_incomplete_zkapp_updates =
                  incomplete_zkapp_updates_from_old_proof
              }
            in
            (*This block is for when there's a proof emitted so Option.
              value_exn is safe here
              [latest_ledger_proof] generates ordered transactions
              appropriately*)
            Ok (latest_ledger_proof scan_state', scan_state')
        | Error e ->
            Or_error.errorf
              "The new final statement does not connect to the previous \
               proof's statement: %s"
              (Error.to_string_hum e) )
  in
  (result_opt, scan_state')

let required_state_hashes t =
  List.fold ~init:State_hash.Set.empty
    ~f:(fun acc (txns : Transactions_ordered.t) ->
      Transactions_ordered.fold ~init:acc txns
        ~f:(fun acc (t : Transaction_with_witness.t) ->
          Set.add acc (fst t.state_hash) ) )
    (staged_transactions t)

let check_required_protocol_states t ~protocol_states =
  let open Or_error.Let_syntax in
  let required_state_hashes = required_state_hashes t in
  let check_length states =
    let required = State_hash.Set.length required_state_hashes in
    let received = List.length states in
    if required = received then Or_error.return ()
    else
      Or_error.errorf
        !"Required %d protocol states but received %d"
        required received
  in
  (*Don't check further if the lengths dont match*)
  let%bind () = check_length protocol_states in
  let received_state_map =
    List.fold protocol_states ~init:Mina_base.State_hash.Map.empty
      ~f:(fun m ps ->
        State_hash.Map.set m
          ~key:(State_hash.With_state_hashes.state_hash ps)
          ~data:ps )
  in
  let protocol_states_assoc =
    List.filter_map
      (State_hash.Set.to_list required_state_hashes)
      ~f:(State_hash.Map.find received_state_map)
  in
  let%map () = check_length protocol_states_assoc in
  protocol_states_assoc

let write_all_proofs_to_disk ~signature_kind ~proof_cache_db
    { Stable.Latest.scan_state = uncached
    ; previous_incomplete_zkapp_updates = tx_list, border_status
    } =
  let f1 proof =
    { With_hash.data =
        Ledger_proof.Cached.write_proof_to_disk ~proof_cache_db proof
    ; hash = Ledger_proof_with_hash.hash proof
    }
  in
  { scan_state =
      Parallel_scan.State.map
        (Parallel_scan.State.of_stable uncached)
        ~f1
        ~f2:
          (Transaction_with_witness.write_all_proofs_to_disk ~signature_kind
             ~proof_cache_db )
  ; previous_incomplete_zkapp_updates =
      ( List.map
          ~f:
            (Transaction_with_witness.write_all_proofs_to_disk ~signature_kind
               ~proof_cache_db )
          tx_list
      , border_status )
  }

let read_all_proofs_from_disk
    { scan_state = cached
    ; previous_incomplete_zkapp_updates = tx_list, border_status
    } =
  let f1 { With_hash.data = proof; hash = _ } =
    Ledger_proof.Cached.read_proof_from_disk proof
  in
  let scan_state =
    Parallel_scan.State.map ~f1
      ~f2:Transaction_with_witness.read_all_proofs_from_disk cached
    |> Parallel_scan.State.to_stable
  in
  Stable.Latest.
    { scan_state
    ; previous_incomplete_zkapp_updates =
        ( List.map ~f:Transaction_with_witness.read_all_proofs_from_disk tx_list
        , border_status )
    }

module Border_status = struct
  type t = [ `Border_block_continued_in_the_next_tree of bool ]
  [@@deriving bin_io_unversioned]
end

let bin_writer_stable : t Bin_prot.Type_class.writer =
  let merge : Ledger_proof_with_hash.t Bin_prot.Type_class.writer =
    { size =
        (fun { With_hash.data; _ } ->
          Ledger_proof.Cached.bin_writer_stable.size data )
    ; write =
        (fun buf ~pos { With_hash.data; _ } ->
          Ledger_proof.Cached.bin_writer_stable.write buf ~pos data )
    }
  in
  let base : Transaction_with_witness.t Bin_prot.Type_class.writer =
    { size =
        (fun x ->
          Transaction_with_witness.Stable.Latest.bin_size_t
            (Transaction_with_witness.read_all_proofs_from_disk x) )
    ; write =
        (fun buf ~pos x ->
          Transaction_with_witness.Stable.Latest.bin_write_t buf ~pos
            (Transaction_with_witness.read_all_proofs_from_disk x) )
    }
  in
  let scan_state = Parallel_scan.State.Stable.V2.bin_writer_t merge base in
  let tx_list = Bin_prot.Type_class.bin_writer_list base in
  let border_status = Border_status.bin_writer_t in
  { size =
      (fun { scan_state = s; previous_incomplete_zkapp_updates = txs, border } ->
        scan_state.size (Parallel_scan.State.to_stable s)
        + tx_list.size txs + border_status.size border )
  ; write =
      (fun buf ~pos
           { scan_state = s; previous_incomplete_zkapp_updates = txs, border } ->
        let pos = scan_state.write buf ~pos (Parallel_scan.State.to_stable s) in
        let pos = tx_list.write buf ~pos txs in
        border_status.write buf ~pos border )
  }

module For_tests = struct
  let pending_transactions t =
    List.concat (Parallel_scan.pending_data t.scan_state)
end
