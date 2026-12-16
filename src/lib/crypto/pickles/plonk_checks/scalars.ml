(* The constant term of the kimchi linearization, evaluated by interpreting the
   RPN tokens of [Kimchi_bindings.Protocol.Linearization]. The tokens are in
   the order that OCaml evaluates the equivalent infix code, so the [Env]
   primitives are called in the same order as that code would call them. *)

(* The token matches use a catch-all to fail on tokens that cannot occur in
   the position being matched. *)
[@@@warning "-4"]

type curr_or_next = Curr | Next [@@deriving hash, eq, compare, sexp]

module Gate_type = struct
  module T = struct
    type t = Kimchi_types.gate_type =
      | Zero
      | Generic
      | Poseidon
      | CompleteAdd
      | VarBaseMul
      | EndoMul
      | EndoMulScalar
      | Lookup
      | RangeCheck0
      | RangeCheck1
      | ForeignFieldAdd
      | ForeignFieldMul
      | Xor16
      | Rot64
    [@@deriving hash, eq, compare, sexp]
  end

  include Core_kernel.Hashable.Make (T)
  include T
end

module Lookup_pattern = struct
  module T = struct
    type t = Kimchi_types.lookup_pattern =
      | Xor
      | Lookup
      | RangeCheck
      | ForeignFieldMul
    [@@deriving hash, eq, compare, sexp]
  end

  include Core_kernel.Hashable.Make (T)
  include T
end

module Column = struct
  open Core_kernel

  module T = struct
    type t =
      | Witness of int
      | Index of Gate_type.t
      | Coefficient of int
      | LookupTable
      | LookupSorted of int
      | LookupAggreg
      | LookupKindIndex of Lookup_pattern.t
      | LookupRuntimeSelector
      | LookupRuntimeTable
    [@@deriving hash, eq, compare, sexp]
  end

  include Hashable.Make (T)
  include T
end

module Env = struct
  type 'a t =
    { add : 'a -> 'a -> 'a
    ; sub : 'a -> 'a -> 'a
    ; mul : 'a -> 'a -> 'a
    ; pow : 'a * int -> 'a
    ; square : 'a -> 'a
    ; zk_polynomial : 'a
    ; omega_to_minus_zk_rows : 'a
    ; zeta_to_n_minus_1 : 'a
    ; zeta_to_srs_length : 'a Lazy.t
    ; var : Column.t * curr_or_next -> 'a
    ; field : string -> 'a
    ; cell : 'a -> 'a
    ; alpha_pow : int -> 'a
    ; double : 'a -> 'a
    ; endo_coefficient : 'a
    ; mds : int * int -> 'a
    ; srs_length_log2 : int
    ; vanishes_on_zero_knowledge_and_previous_rows : 'a
    ; joint_combiner : 'a
    ; beta : 'a
    ; gamma : 'a
    ; unnormalized_lagrange_basis : bool * int -> 'a
    ; if_feature : Kimchi_types.feature_flag * (unit -> 'a) * (unit -> 'a) -> 'a
    }
end

module type S = sig
  val constant_term : 'a Env.t -> 'a
end

(* The [Z] and [Permutation] columns never appear in the constant term. *)
let to_column (c : Kimchi_types.column) : Column.t =
  match c with
  | Witness i ->
      Witness i
  | Index g ->
      Index g
  | Coefficient i ->
      Coefficient i
  | LookupTable ->
      LookupTable
  | LookupSorted i ->
      LookupSorted i
  | LookupAggreg ->
      LookupAggreg
  | LookupKindIndex p ->
      LookupKindIndex p
  | LookupRuntimeSelector ->
      LookupRuntimeSelector
  | LookupRuntimeTable ->
      LookupRuntimeTable
  | Z ->
      failwith "Scalars: unexpected Z column in the constant term"
  | Permutation _ ->
      failwith "Scalars: unexpected Permutation column in the constant term"

let to_curr_or_next (r : Kimchi_types.curr_or_next) : curr_or_next =
  match r with Curr -> Curr | Next -> Next

let interpret (type a) (env : a Env.t) (tokens : Kimchi_types.polish_token array)
    : a =
  let { Env.add
      ; sub
      ; mul
      ; pow
      ; square
      ; double
      ; var
      ; field
      ; cell
      ; alpha_pow
      ; endo_coefficient
      ; mds
      ; beta
      ; gamma
      ; joint_combiner
      ; vanishes_on_zero_knowledge_and_previous_rows
      ; unnormalized_lagrange_basis
      ; if_feature
      ; _
      } =
    env
  in
  (* A [Store]'s cache slot is its position among all the [Store]s, so that it
     does not depend on which [if_feature] branches are evaluated, or how
     often. *)
  let n_stores = ref 0 in
  let store_slot =
    Array.map tokens ~f:(function
      | Store ->
          let slot = !n_stores in
          incr n_stores ; slot
      | _ ->
          -1 )
  in
  let cache : a option array = Array.create ~len:!n_stores None in
  let rec eval ~start ~len : a =
    let stack = ref [] in
    let push x = stack := x :: !stack in
    let pop () =
      match !stack with
      | x :: rest ->
          stack := rest ;
          x
      | [] ->
          failwith "Scalars: stack underflow"
    in
    (* The left operand of a binary operator is on top of the stack. *)
    let binop op =
      let left = pop () in
      let right = pop () in
      push (op left right)
    in
    let i = ref start in
    let next_token () =
      if !i + 1 < start + len then Some tokens.(!i + 1) else None
    in
    while !i < start + len do
      ( match tokens.(!i) with
      | Constant EndoCoefficient ->
          push endo_coefficient
      | Constant (Mds (row, col)) ->
          push (mds (row, col))
      | Constant (Literal hex) ->
          push (field hex)
      | Challenge Alpha -> (
          match next_token () with
          | Some (Pow n) ->
              push (alpha_pow n) ;
              incr i
          | _ ->
              failwith "Scalars: alpha is not followed by Pow" )
      | Challenge Beta ->
          push beta
      | Challenge Gamma ->
          push gamma
      | Challenge JointCombiner ->
          push joint_combiner
      | Cell (col, row) ->
          push (cell (var (to_column col, to_curr_or_next row)))
      | Dup -> (
          let x = pop () in
          match next_token () with
          | Some Add ->
              push (double x) ;
              incr i
          | Some Mul ->
              push (square x) ;
              incr i
          | _ ->
              failwith "Scalars: Dup is not followed by Add or Mul" )
      | Pow n ->
          push (pow (pop (), n))
      | Add ->
          binop add
      | Sub ->
          binop sub
      | Mul ->
          binop mul
      | VanishesOnZeroKnowledgeAndPreviousRows ->
          push vanishes_on_zero_knowledge_and_previous_rows
      | UnnormalizedLagrangeBasis (zk_rows, offset) ->
          push (unnormalized_lagrange_basis (zk_rows, offset))
      | Store ->
          cache.(store_slot.(!i)) <- Some (pop ())
      | Load slot ->
          push (Option.value_exn cache.(slot))
      | SkipIfNot (feature, n_true) ->
          (* [SkipIfNot (f, n_true); <true>; SkipIf (f, n_false); <false>] *)
          let true_start = !i + 1 in
          let after_true = true_start + n_true in
          let n_false =
            match tokens.(after_true) with
            | SkipIf (_, n_false) ->
                n_false
            | _ ->
                failwith "Scalars: SkipIfNot is not matched by a SkipIf"
          in
          let false_start = after_true + 1 in
          push
            (if_feature
               ( feature
               , (fun () -> eval ~start:true_start ~len:n_true)
               , fun () -> eval ~start:false_start ~len:n_false ) ) ;
          i := false_start + n_false - 1
      | SkipIf _ ->
          failwith "Scalars: SkipIf is not preceded by a SkipIfNot" ) ;
      incr i
    done ;
    let result = pop () in
    if not (List.is_empty !stack) then
      failwith "Scalars: values left on the stack" ;
    result
  in
  eval ~start:0 ~len:(Array.length tokens)

(* The step circuit uses the feature-generic linearization, so that one
   verification key covers every configuration of optional gates. *)
let tick_feature_flags : Kimchi_types.feature_flags option = None

(* The wrap circuit uses no optional gates or lookups. *)
let tock_feature_flags : Kimchi_types.feature_flags option =
  Some
    { range_check0 = false
    ; range_check1 = false
    ; foreign_field_add = false
    ; foreign_field_mul = false
    ; xor = false
    ; rot = false
    ; lookup_features =
        { patterns =
            { xor = false
            ; lookup = false
            ; range_check = false
            ; foreign_field_mul = false
            }
        ; joint_lookup_used = false
        ; uses_runtime_tables = false
        }
    }

let tick_constant_term_tokens =
  lazy
    (fst
       (Kimchi_bindings.Protocol.Linearization.fp_linearization_tokens
          tick_feature_flags ) )

let tock_constant_term_tokens =
  lazy
    (fst
       (Kimchi_bindings.Protocol.Linearization.fq_linearization_tokens
          tock_feature_flags ) )

module Tick : S = struct
  let constant_term env = interpret env (Lazy.force tick_constant_term_tokens)
end

module Tock : S = struct
  let constant_term env = interpret env (Lazy.force tock_constant_term_tokens)
end
