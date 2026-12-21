(* vote.ml -- the votes of a proposal: the actions on its account, counted as
   the contract's vote reducer counts them. *)

open Core
open Signature_lib
module Field = Snark_params.Tick.Field
module Actions = Mina_base.Zkapp_account.Actions

type choice = Yay | Nay | Abstain [@@deriving equal, sexp_of]

type t = { choice : choice; voter : Public_key.Compressed.t }
[@@deriving equal, sexp_of]

let public_key ~x ~is_odd =
  let open Or_error.Let_syntax in
  let%map is_odd =
    if Field.equal is_odd Field.zero then Ok false
    else if Field.equal is_odd Field.one then Ok true
    else Or_error.error_string "the parity of a public key is not a boolean"
  in
  { Public_key.Compressed.Poly.x; is_odd }

(* An action hashes the same with and without a zero that fills its last
   block, so an archive can hold either form. *)
let fields ~width data =
  let length = Array.length data in
  if length = width then Ok data
  else if width % 2 = 0 && length = width - 1 then
    Ok (Array.append data [| Field.zero |])
  else if
    width % 2 = 1
    && length = width + 1
    && Field.equal (Array.last data) Field.zero
  then Ok (Array.sub data ~pos:0 ~len:width)
  else Or_error.errorf "expected %d fields, got %d" width length

let of_action action =
  let open Or_error.Let_syntax in
  let%bind action = fields ~width:3 action in
  let%bind choice =
    match Field.to_string action.(0) with
    | "1" ->
        Ok Yay
    | "2" ->
        Ok Nay
    | "3" ->
        Ok Abstain
    | other ->
        Or_error.errorf "unknown vote %s" other
  in
  let%map voter = public_key ~x:action.(1) ~is_odd:action.(2) in
  { choice; voter }

(* The action state after the actions of each account update, in order. *)
let action_state updates =
  List.fold updates ~init:Actions.empty_state_element ~f:(fun state actions ->
      if List.is_empty actions then state
      else Actions.push_events state (Actions.of_event_list actions) )

(* Only the first vote of a key counts. *)
let count ~weight votes =
  let count, (_ : Public_key.Compressed.Set.t) =
    List.fold votes ~init:(Acceptance.no_votes, Public_key.Compressed.Set.empty)
      ~f:(fun (count, seen) { choice; voter } ->
        if Set.mem seen voter then (count, seen)
        else
          let weight = weight voter in
          let count =
            match choice with
            | Yay ->
                { count with yay = Bigint.(count.yay + weight) }
            | Nay ->
                { count with nay = Bigint.(count.nay + weight) }
            | Abstain ->
                { count with abstain = Bigint.(count.abstain + weight) }
          in
          (count, Set.add seen voter) )
  in
  count
