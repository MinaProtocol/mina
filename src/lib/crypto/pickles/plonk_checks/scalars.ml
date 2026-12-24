(* The terms of the kimchi linearization, evaluated by interpreting the RPN
   tokens of [Kimchi_bindings.Protocol.Linearization]. The tokens are in
   the order that OCaml evaluates the equivalent infix code, so the [Env]
   primitives are called in the same order as that code would call them. *)

(* The token matches use a catch-all to fail on tokens that cannot occur in
   the position being matched. *)
[@@@warning "-4"]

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

module Env = struct
  type 'a t =
    { add : 'a -> 'a -> 'a
    ; sub : 'a -> 'a -> 'a
    ; mul : 'a -> 'a -> 'a
    ; pow : 'a * int -> 'a
    ; square : 'a -> 'a
    ; zeta : 'a
    ; zk_polynomial : 'a
    ; omega_to_minus_zk_rows : 'a
    ; zeta_to_n_minus_1 : 'a
    ; zeta_to_srs_length : 'a Lazy.t
    ; var : Kimchi_types.column * Kimchi_types.curr_or_next -> 'a
    ; field : string -> 'a
    ; cell : 'a -> 'a
    ; alpha_pow : int -> 'a
    ; double : 'a -> 'a
    ; endo_coefficient : 'a
    ; mds : int * int -> 'a
    ; permutation_shift : int -> 'a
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
  (** The constant term, without the permutation argument. *)
  val constant_term : 'a Env.t -> 'a

  (** The constant term of the permutation argument's main constraint. *)
  val permutation_constant_term : 'a Env.t -> 'a

  val permutation_scalar : 'a Env.t -> 'a
end

let interpret (type a) (env : a Env.t)
    (tokens : Kimchi_types.polish_token_for_ocaml_evaluation_order array) : a =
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
      ; permutation_shift
      ; beta
      ; gamma
      ; joint_combiner
      ; zeta
      ; zk_polynomial
      ; vanishes_on_zero_knowledge_and_previous_rows
      ; unnormalized_lagrange_basis
      ; if_feature
      ; _
      } =
    env
  in
  (* A [PopIntoCache]'s cache slot is its position among all the
     [PopIntoCache]s, so that it does not depend on which [if_feature] branches
     are evaluated, or how often. *)
  let n_slots = ref 0 in
  let cache_slot =
    Array.map tokens ~f:(function
      | PopIntoCache ->
          let slot = !n_slots in
          incr n_slots ; slot
      | _ ->
          -1 )
  in
  let cache : a option array = Array.create ~len:!n_slots None in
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
    let binop op =
      let second = pop () in
      let first = pop () in
      push (op second first)
    in
    let i = ref start in
    while !i < start + len do
      ( match tokens.(!i) with
      | Constant EndoCoefficient ->
          push endo_coefficient
      | Constant (Mds (row, col)) ->
          push (mds (row, col))
      | Constant (PermutationShift i) ->
          push (permutation_shift i)
      | Constant (Literal hex) ->
          push (field hex)
      | Challenge Alpha ->
          failwith "Scalars: alpha occurs only as AlphaPow"
      | AlphaPow n ->
          push (alpha_pow n)
      | Challenge Beta ->
          push beta
      | Challenge Gamma ->
          push gamma
      | Challenge JointCombiner ->
          push joint_combiner
      | Cell (col, row) ->
          push (cell (var (col, row)))
      | VanishesOnZeroKnowledgeAndPreviousRows ->
          push vanishes_on_zero_knowledge_and_previous_rows
      | PermutationVanishingPolynomial ->
          push zk_polynomial
      | Identity ->
          push zeta
      | UnnormalizedLagrangeBasis (zk_rows, offset) ->
          push (unnormalized_lagrange_basis (zk_rows, offset))
      | Pow n ->
          push (pow (pop (), n))
      | Double ->
          push (double (pop ()))
      | Square ->
          push (square (pop ()))
      | AddSecondAndFirst ->
          binop add
      | SubFirstFromSecond ->
          binop sub
      | MulSecondByFirst ->
          binop mul
      | PopIntoCache ->
          cache.(cache_slot.(!i)) <- Some (pop ())
      | PushFromCache slot ->
          push (Option.value_exn cache.(slot))
      | IfFeature (feature, n_true) ->
          let true_start = !i + 1 in
          let after_true = true_start + n_true in
          let n_false =
            match tokens.(after_true) with
            | Else n_false ->
                n_false
            | _ ->
                failwith "Scalars: IfFeature is not matched by an Else"
          in
          let false_start = after_true + 1 in
          push
            (if_feature
               ( feature
               , (fun () -> eval ~start:true_start ~len:n_true)
               , fun () -> eval ~start:false_start ~len:n_false ) ) ;
          i := false_start + n_false - 1
      | Else _ ->
          failwith "Scalars: Else is not preceded by an IfFeature" ) ;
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

let terms (constant_term, permutation_constant_term, index_terms) =
  match index_terms with
  | [| ("Permutation(6)", permutation_scalar) |] ->
      (constant_term, permutation_constant_term, permutation_scalar)
  | _ ->
      failwith "Scalars: expected Permutation(6) to be the only index term"

let tick_tokens =
  lazy
    (terms
       (Kimchi_bindings.Protocol.Linearization.fp_linearization_tokens
          tick_feature_flags ) )

let tock_tokens =
  lazy
    (terms
       (Kimchi_bindings.Protocol.Linearization.fq_linearization_tokens
          tock_feature_flags ) )

module Tick : S = struct
  let constant_term env = interpret env (fst3 (Lazy.force tick_tokens))

  let permutation_constant_term env =
    interpret env (snd3 (Lazy.force tick_tokens))

  let permutation_scalar env = interpret env (trd3 (Lazy.force tick_tokens))
end

module Tock : S = struct
  let constant_term env = interpret env (fst3 (Lazy.force tock_tokens))

  let permutation_constant_term env =
    interpret env (snd3 (Lazy.force tock_tokens))

  let permutation_scalar env = interpret env (trd3 (Lazy.force tock_tokens))
end
