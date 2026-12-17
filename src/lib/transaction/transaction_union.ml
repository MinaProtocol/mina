open Core_kernel
open Mina_base
open Signature_lib
open Snark_params.Tick
open Currency
module Tag = Transaction_union_tag
module Payload = Transaction_union_payload

(** [fee_remainder] is the part of the coinbase's credited amount that comes
    from the block's unsettled fee excess rather than from minting. It is not
    part of the payload, and so not covered by the signature: it is pinned
    instead by the fee excess registers of the statement, which a coinbase moves
    by exactly its negation. *)
type ('payload, 'pk, 'signature, 'fee) t_ =
  { payload : 'payload
  ; signer : 'pk
  ; signature : 'signature
  ; fee_remainder : 'fee
  }
[@@deriving equal, sexp, hash, hlist]

type t = (Payload.t, Public_key.t, Signature.t, Fee.t) t_

type var = (Payload.var, Public_key.var, Signature.var, Fee.var) t_

let typ : (var, t) Typ.t =
  Typ.of_hlistable
    [ Payload.typ; Public_key.typ; Schnorr.Chunked.Signature.typ; Fee.typ ]
    ~var_to_hlist:t__to_hlist ~var_of_hlist:t__of_hlist
    ~value_to_hlist:t__to_hlist ~value_of_hlist:t__of_hlist

(** For SNARK purposes, we inject [Transaction.t]s into a single-variant 'tagged-union' record capable of
    representing all the variants. We interpret the fields of this union in different ways depending on
    the value of the [payload.body.tag] field, which represents which variant of [Transaction.t] the value
    corresponds to.

    Sometimes we interpret fields in surprising ways in different cases to save as much space in the SNARK as possible (e.g.,
    [payload.body.public_key] is interpreted as the recipient of a payment, the new delegate of a stake
    delegation command, and a fee transfer recipient for both coinbases and fee-transfers.
*)
let of_transaction : Signed_command.t Transaction.Poly.t -> t = function
  | Command cmd ->
      let Signed_command.Poly.{ payload; signer; signature } =
        (cmd :> Signed_command.t)
      in
      { payload = Transaction_union_payload.of_user_command_payload payload
      ; signer
      ; signature
      ; fee_remainder = Fee.zero
      }
  | Coinbase { receiver; fee_transfer; amount; fee_remainder } ->
      let { Coinbase.Fee_transfer.receiver_pk = other_pk; fee = other_amount } =
        Option.value
          ~default:
            (Coinbase.Fee_transfer.create ~receiver_pk:receiver ~fee:Fee.zero)
          fee_transfer
      in
      { payload =
          { common =
              { fee = other_amount
              ; fee_token = Token_id.default
              ; fee_payer_pk = other_pk
              ; nonce = Account.Nonce.zero
              ; valid_until = Mina_numbers.Global_slot_since_genesis.max_value
              ; memo = Signed_command_memo.empty
              }
          ; body =
              { source_pk = other_pk
              ; receiver_pk = receiver
              ; token_id = Token_id.default
              ; (* The circuit works from the total credited to the receiver;
                   [fee_remainder] says how much of it came from the excess
                   rather than from minting. *)
                amount = Option.value_exn (Amount.add_fee amount fee_remainder)
              ; tag = Tag.Coinbase
              }
          }
      ; signer = Public_key.decompress_exn other_pk
      ; signature = Signature.dummy
      ; fee_remainder
      }
  | Fee_transfer tr -> (
      let two { Fee_transfer.receiver_pk = pk1; fee = fee1; fee_token }
          { Fee_transfer.receiver_pk = pk2; fee = fee2; fee_token = token_id } :
          t =
        { payload =
            { common =
                { fee = fee2
                ; fee_token
                ; fee_payer_pk = pk2
                ; nonce = Account.Nonce.zero
                ; valid_until = Mina_numbers.Global_slot_since_genesis.max_value
                ; memo = Signed_command_memo.empty
                }
            ; body =
                { source_pk = pk2
                ; receiver_pk = pk1
                ; token_id
                ; amount = Amount.of_fee fee1
                ; tag = Tag.Fee_transfer
                }
            }
        ; signer = Public_key.decompress_exn pk2
        ; signature = Signature.dummy
        ; fee_remainder = Fee.zero
        }
      in
      match Fee_transfer.to_singles tr with
      | `One ({ receiver_pk; fee = _; fee_token } as t) ->
          two t
            (Fee_transfer.Single.create ~receiver_pk ~fee:Fee.zero ~fee_token)
      | `Two (t1, t2) ->
          two t1 t2 )

(** The coinbase [of_transaction] encoded, for the cases where it is needed
    back. The payload carries the total credited to the receiver, so the minted
    amount is that less the fee remainder -- the same arithmetic the circuit
    does, kept here so the two cannot drift apart. *)
let to_coinbase_exn (t : t) : Coinbase.t =
  match t.payload.body.tag with
  | Tag.Coinbase ->
      let fee_transfer =
        if Fee.equal t.payload.common.fee Fee.zero then None
        else
          Some
            (Coinbase.Fee_transfer.create
               ~receiver_pk:t.payload.common.fee_payer_pk
               ~fee:t.payload.common.fee )
      in
      let amount =
        Option.value_exn
          (Amount.sub t.payload.body.amount (Amount.of_fee t.fee_remainder))
      in
      Coinbase.create ~amount ~receiver:t.payload.body.receiver_pk ~fee_transfer
        ~fee_remainder:t.fee_remainder
      |> Or_error.ok_exn
  | Payment | Stake_delegation | Fee_transfer ->
      failwith "Transaction_union.to_coinbase_exn: not a coinbase"

let fee_excess (t : t) =
  Transaction_union_payload.fee_excess ~fee_remainder:t.fee_remainder t.payload

let expected_supply_increase (t : t) =
  Transaction_union_payload.expected_supply_increase
    ~fee_remainder:t.fee_remainder t.payload
