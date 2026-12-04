(* mina_caqti.ml -- Mina helpers for the Caqti database bindings *)

open Async
open Core_kernel
open Mina_base

(* Build every request once, when its function is defined, never per call:
     let find =
       let query = find_req ... in
       fun (module Conn : CONNECTION) x -> Conn.find query x
   Caqti 2.0.1 keys the server-side PREPARE by the identity of the
   [Caqti_request.t] value, so a request built on each call is prepared again
   on every pooled connection and stays there for the life of the connection.
   Use [~oneshot:true] only for SQL text that embeds its values and takes
   [Caqti_type.unit] parameters: Caqti 2.0.1 sends a oneshot query without its
   parameter types. *)
let find_req ?oneshot t u s = Caqti_request.Infix.(t ->! u) ?oneshot s

let find_opt_req ?oneshot t u s = Caqti_request.Infix.(t ->? u) ?oneshot s

let collect_req ?oneshot t u s = Caqti_request.Infix.(t ->* u) ?oneshot s

let exec_req ?oneshot t s =
  Caqti_request.Infix.(t ->. Caqti_type.unit) ?oneshot s

module type CONNECTION = sig
  include Caqti_async.CONNECTION

  (** Code expects any queries to differing sources to never interfere. *)
  val source : Uri.t
end

module Wrap
    (Conn : Caqti_async.CONNECTION) (Arg : sig
      val source : Uri.t
    end) : CONNECTION = struct
  include Conn
  include Arg
end

let wrap_conn (module Conn : Caqti_async.CONNECTION) ~source =
  let module Conn =
    Wrap
      (Conn)
      (struct
        let source = source
      end)
  in
  (module Conn : CONNECTION)

module Pool = struct
  type ('a, 'e) t = { source : Uri.t; pool : ('a, 'e) Caqti_async.Pool.t }

  let wrap ~source pool = { source; pool }

  let use (f : (module CONNECTION) -> 'a) pool =
    Caqti_async.Pool.use
      (fun (module Conn : Caqti_async.CONNECTION) ->
        f (wrap_conn (module Conn) ~source:pool.source) )
      pool.pool
end

let connect_pool ?max_size uri =
  let size = max_size in
  let%map.Result pool =
    Caqti_async.connect_pool
      ~pool_config:
        Caqti_pool_config.(
          merge_left (default_from_env ()) (create ?max_size:size ()))
      uri
  in
  Pool.wrap ~source:uri pool

let connect uri =
  let%map.Deferred.Result conn = Caqti_async.connect uri in
  wrap_conn ~source:uri conn

module Type_spec = struct
  type (_, _) t =
    | [] : (unit, unit) t
    | ( :: ) : 'c Caqti_type.t * ('a, 'b) t -> ('c -> 'a, 'c * 'b) t

  let rec to_rep : 'hlist 'tuple. ('hlist, 'tuple) t -> 'tuple Caqti_type.t =
    fun (type hlist tuple) (spec : (hlist, tuple) t) ->
     match spec with
     | [] ->
         (Caqti_type.unit : tuple Caqti_type.t)
     | rep :: spec ->
         Caqti_type.t2 rep (to_rep spec)

  let rec hlist_to_tuple :
            'hlist 'tuple.
            ('hlist, 'tuple) t -> (unit, 'hlist) H_list.t -> 'tuple =
    fun (type hlist tuple) (spec : (hlist, tuple) t)
        (l : (unit, hlist) H_list.t) ->
     match (spec, l) with
     | [], [] ->
         (() : tuple)
     | _ :: spec, x :: l ->
         ((x, hlist_to_tuple spec l) : tuple)

  let rec tuple_to_hlist :
            'hlist 'tuple.
            ('hlist, 'tuple) t -> 'tuple -> (unit, 'hlist) H_list.t =
    fun (type hlist tuple) (spec : (hlist, tuple) t) (t : tuple) ->
     match (spec, t) with
     | [], () ->
         ([] : (unit, hlist) H_list.t)
     | _ :: spec, (x, t) ->
         x :: tuple_to_hlist spec t

  let custom_type ~to_hlist ~of_hlist tys =
    let encode t = Ok (hlist_to_tuple tys (to_hlist t)) in
    let decode t = Ok (of_hlist (tuple_to_hlist tys t)) in
    Caqti_type.custom ~encode ~decode (to_rep tys)
end

module Vector = struct
  type (_, _, _, _) t =
    | [] : ('elem, unit, unit, Pickles_types.Nat.z) t
    | ( :: ) :
        'elem Caqti_type.t * ('elem, 'fun_t, 'tup_t, 'n) t
        -> ('elem, 'elem -> 'fun_t, 'elem * 'tup_t, 'n Pickles_types.Nat.s) t

  let rec vec_to_hlist :
            'elem 'hlist 'tup 'n.
               ('elem, 'hlist, 'tup, 'n) t
            -> ('elem, 'n) Pickles_types.Vector.t
            -> (unit, 'hlist) H_list.t =
    fun (type elem hlist tup n) (spec : (elem, hlist, tup, n) t)
        (v : (elem, n) Pickles_types.Vector.t) ->
     match (spec, v) with
     | [], [] ->
         ([] : (unit, hlist) H_list.t)
     | _ :: spec, x :: v ->
         x :: vec_to_hlist spec v

  let rec hlist_to_vec :
            'elem 'hlist 'tup 'n.
               ('elem, 'hlist, 'tup, 'n) t
            -> (unit, 'hlist) H_list.t
            -> ('elem, 'n) Pickles_types.Vector.t =
    fun (type elem hlist tup n) (spec : (elem, hlist, tup, n) t)
        (l : (unit, hlist) H_list.t) ->
     match (spec, l) with
     | _ :: spec, x :: l ->
         (x :: hlist_to_vec spec l : (elem, n) Pickles_types.Vector.t)
     | [], [] ->
         []

  module type Intf = sig
    (** defines a function type, like ['elem -> 'elem -> ... -> 'elem -> unit] *)
    type 'elem fun_t

    (** defines a tuple type, like ['elem * 'elem * ... * 'elem * unit] *)
    type 'elem tup_t

    type n

    val spec : 'elem Caqti_type.t -> ('elem, 'elem fun_t, 'elem tup_t, n) t

    val type_spec : 'elem Caqti_type.t -> ('elem fun_t, 'elem tup_t) Type_spec.t
  end

  let rec spec_of_nat :
      type n. n Plonkish_prelude.Nat.nat -> (module Intf with type n = n) =
    function
    | Z ->
        let module N = struct
          type 'elem fun_t = unit

          type 'elem tup_t = unit

          type n = Pickles_types.Nat.z

          let spec _ = []

          let type_spec _ = Type_spec.[]
        end in
        (module N : Intf with type n = n)
    | S p ->
        let (module Prev) = spec_of_nat p in
        let module N = struct
          type 'elem fun_t = 'elem -> 'elem Prev.fun_t

          type 'elem tup_t = 'elem * 'elem Prev.tup_t

          type n = Prev.n Pickles_types.Nat.s

          let spec :
              type elem.
              elem Caqti_type.t -> (elem, elem fun_t, elem tup_t, n) t =
           fun t -> t :: Prev.spec t

          let type_spec :
              'elem Caqti_type.t -> ('elem fun_t, 'elem tup_t) Type_spec.t =
           fun t -> t :: Prev.type_spec t
        end in
        (module N : Intf with type n = n)

  let typ :
      type elem n.
         elem Caqti_type.t * n Plonkish_prelude.Nat.nat
      -> (elem, n) Pickles_types.Vector.vec Caqti_type.t =
   fun (elem, n) ->
    let (module M) = spec_of_nat n in
    Type_spec.custom_type
      ~to_hlist:(vec_to_hlist (M.spec elem))
      ~of_hlist:(hlist_to_vec (M.spec elem))
      (M.type_spec elem)
end

(* build coding for array type that can be interpreted as a string

   for example, the ocaml string array `[| "foo"; "bar"; "baz" |]` would be encoded to
   `'{foo, bar, baz}'` for postgresql. There is no need to add the single quotes,
   as caqti does this when using a string representation.
   type annotations are necessary for array values in postgresql, e.g.
   `SELECT id FROM zkapp_states WHERE element_ids = '{foo,bar,baz,...}'::string[]`
*)

let make_coding (type a) ~(elem_to_string : a -> string)
    ~(elem_of_string : string -> a) =
  let encode xs =
    Array.map xs ~f:(Option.value_map ~f:elem_to_string ~default:"NULL")
    |> String.concat_array ~sep:", "
    |> sprintf "{ %s }" |> Result.return
  in
  let decode s =
    let open Result.Let_syntax in
    let error = "Failed to decode nullable array" in
    let decode_elem = function
      | "NULL" | "null" ->
          return None
      | elem -> (
          try return @@ Option.some @@ elem_of_string elem
          with _ -> Result.fail error )
    in
    String.chop_prefix ~prefix:"{" s
    |> Result.of_option ~error
    >>= fun s ->
    String.chop_suffix ~suffix:"}" s
    |> Result.of_option ~error
    >>= fun s ->
    String.filter ~f:(Char.( <> ) ' ') s
    |> String.split ~on:','
    |> List.filter ~f:(fun s -> not @@ String.is_empty s)
    |> List.map ~f:decode_elem |> Result.all >>| List.to_array
  in
  (encode, decode)

(** this type may require type annotations in queries, eg.
   `SELECT id FROM zkapp_states WHERE element_ids = ?::int[]`
*)
let array_nullable_int_typ =
  let encode, decode =
    make_coding ~elem_to_string:Int.to_string ~elem_of_string:Int.of_string
  in
  Caqti_type.custom ~encode ~decode Caqti_type.string

let array_int_typ : int array Caqti_type.t =
  let open Result.Let_syntax in
  let encode xs = return @@ Array.map ~f:Option.some xs in
  let decode xs =
    Option.all (Array.to_list xs)
    |> Result.of_option
         ~error:"Failed to decode int array, encountered NULL value"
    >>| Array.of_list
  in
  Caqti_type.custom array_nullable_int_typ ~encode ~decode

(** this type may require type annotations in queries, eg.
   `SELECT id FROM zkapp_states WHERE element_ids = ?::bigint[]`
*)
let array_nullable_int64_typ =
  let encode, decode =
    make_coding ~elem_to_string:Int64.to_string ~elem_of_string:Int64.of_string
  in
  Caqti_type.custom ~encode ~decode Caqti_type.string

let array_int64_typ : int64 array Caqti_type.t =
  let open Result.Let_syntax in
  let encode xs = return @@ Array.map ~f:Option.some xs in
  let decode xs =
    Option.all (Array.to_list xs)
    |> Result.of_option
         ~error:"Failed to decode int64 array, encountered NULL value"
    >>| Array.of_list
  in
  Caqti_type.custom array_nullable_int64_typ ~encode ~decode

(*** this type may require type annotations in queries, e.g.
   `SELECT id FROM zkapp_states WHERE element_ids = ?::string[]`
*)
let array_nullable_string_typ =
  let encode, decode =
    make_coding ~elem_to_string:Fn.id ~elem_of_string:Fn.id
  in
  Caqti_type.custom ~encode ~decode Caqti_type.string

let array_string_typ : string array Caqti_type.t =
  let open Result.Let_syntax in
  let encode xs = return @@ Array.map ~f:Option.some xs in
  let decode xs =
    Option.all (Array.to_list xs)
    |> Result.of_option
         ~error:"Failed to decode string array, encountered NULL value"
    >>| Array.of_list
  in
  Caqti_type.custom array_nullable_string_typ ~encode ~decode

(* process a Caqti query on list of items
   if we were instead to simply map the query over the list,
    we'd get "in use" assertion failures for the connection
   the bind makes sure the connection is available for
    each query
*)
let rec deferred_result_list_fold ls ~init ~f =
  let open Deferred.Result.Let_syntax in
  match ls with
  | [] ->
      return init
  | h :: t ->
      let%bind init = f init h in
      deferred_result_list_fold t ~init ~f

let deferred_result_list_mapi ~f xs =
  let open Deferred.Result.Let_syntax in
  deferred_result_list_fold xs ~init:(0, []) ~f:(fun (index, acc) x ->
      let%map res = f index x in
      (Int.succ index, res :: acc) )
  >>| snd >>| List.rev

let deferred_result_list_map ~f = deferred_result_list_mapi ~f:(Fn.const f)

let deferred_result_lift_opt :
    ('a, 'err) Deferred.Result.t option -> ('a option, 'err) Deferred.Result.t =
  let open Deferred.Result.Let_syntax in
  function Some x -> x >>| Option.some | None -> return None

let add_if_some (f : 'arg -> ('res, 'err) Deferred.Result.t) :
    'arg option -> ('res option, 'err) Deferred.Result.t =
  Fn.compose deferred_result_lift_opt @@ Option.map ~f

(* if zkApp-related item is Set, run `f` *)
let add_if_zkapp_set (f : 'arg -> ('res, 'err) Deferred.Result.t) :
    'arg Zkapp_basic.Set_or_keep.t -> ('res option, 'err) Deferred.Result.t =
  Fn.compose (add_if_some f) Zkapp_basic.Set_or_keep.to_option

(* if zkApp-related item is Check, run `f` *)
let add_if_zkapp_check (f : 'arg -> ('res, 'err) Deferred.Result.t) :
    'arg Zkapp_basic.Or_ignore.t -> ('res option, 'err) Deferred.Result.t =
  Fn.compose (add_if_some f) Zkapp_basic.Or_ignore.to_option

(* `select_cols ~select:"s0" ~table_name:"t0" ~cols:["col0";"col1";...] ()`
   creates the string
   `"SELECT s0 FROM t0 WHERE (col0 = $1 OR (col0 IS NULL AND $1 IS NULL)) AND ..."`

   The optional `tannot` function maps column names to type annotations.
*)

let select_cols ~(select : string) ~(table_name : string)
    ?(tannot : string -> string option = Fn.const None) ~(cols : string list) ()
    : string =
  List.mapi cols ~f:(fun ndx col ->
      let param = ndx + 1 in
      let annot =
        match tannot col with None -> "" | Some tannot -> "::" ^ tannot
      in
      sprintf "(%s = $%d%s OR (%s IS NULL AND $%d IS NULL))" col param annot col
        param )
  |> String.concat ~sep:" AND "
  |> sprintf "SELECT %s FROM %s WHERE %s" select table_name

(* `select_cols_from_id ~table_name:"t0" ~cols:["col0";"col1";...]`
   creates the string
   `"SELECT col0,col1,... FROM t0 WHERE id = ?"`
*)
let select_cols_from_id ~(table_name : string) ~(cols : string list) : string =
  let comma_cols = String.concat cols ~sep:"," in
  sprintf "SELECT %s FROM %s WHERE id = ?" comma_cols table_name

(* `"INSERT INTO t0 (col0, col1, ...) VALUES (?, ?, ...)"`, with the type
   annotations of `tannot`. *)
let insert_values ~(table_name : string) ~(tannot : string -> string option)
    ~(cols : string list) : string =
  let values =
    List.map cols ~f:(fun col ->
        match tannot col with None -> "?" | Some tannot -> "?::" ^ tannot )
    |> String.concat ~sep:", "
  in
  sprintf "INSERT INTO %s (%s) VALUES (%s)" table_name
    (String.concat ~sep:", " cols)
    values

(* `insert_into_cols ~returning:ret0 ~table_name:t0 ~cols:["col0";"col1";...]`
   creates the string
   `"INSERT INTO t0 (col0, col1, ...) VALUES (?, ?, ...) RETURNING ret0"`.
   The optional `tannot` function maps column names to type annotations.
   No type annotation is included if `tannot` returns an empty string. *)
let insert_into_cols ~(returning : string) ~(table_name : string)
    ?(tannot : string -> string option = Fn.const None) ~(cols : string list)
    ?(on_conflict : string option) () : string =
  let insert = insert_values ~table_name ~tannot ~cols in
  match on_conflict with
  | Some col ->
      let assignments =
        String.split col ~on:',' |> List.map ~f:String.strip
        |> List.map ~f:(fun col -> sprintf "%s = EXCLUDED.%s" col col)
        |> String.concat ~sep:", "
      in
      sprintf "%s ON CONFLICT (%s) DO UPDATE SET %s RETURNING %s" insert col
        assignments returning
  | None ->
      sprintf "%s RETURNING %s" insert returning

(* Prepared statements. The helpers below take their SQL-shaping arguments,
   build their requests then, and return a [prepared] whose [run] reuses them.
   Build each [prepared] once, in module scope (see the rule at the top of this
   file); a [prepared] built inside a per-call function rebuilds its requests on
   every call. *)

type ('a, 'b) prepared =
  { run :
      'e.
         (module CONNECTION)
      -> 'a
      -> ('b, ([> Caqti_error.call_or_retrieve ] as 'e)) Deferred.Result.t
  }

(* run `select_cols` and return the result, if found
   if not found, run `insert_into_cols` and return the result
*)
let select_insert_into_cols ~(select : string * 'select Caqti_type.t)
    ~(table_name : string) ?tannot ~(cols : string list * 'cols Caqti_type.t) ()
    : ('cols, 'select) prepared =
  let select_req =
    Caqti_request.Infix.(snd cols ->? snd select)
    @@ select_cols ~select:(fst select) ~table_name ?tannot ~cols:(fst cols) ()
  in
  let insert_req =
    Caqti_request.Infix.(snd cols ->! snd select)
    @@ insert_into_cols ~returning:(fst select) ~table_name ?tannot
         ~cols:(fst cols) ()
  in
  { run =
      (fun (module Conn : CONNECTION) (value : 'cols) ->
        let open Deferred.Result.Let_syntax in
        Conn.find_opt select_req value
        >>= function Some id -> return id | None -> Conn.find insert_req value
        )
  }

(* Like [select_insert_into_cols], for a table that keeps each content in one
   row and is read by [id]:

   1. SELECT the row with this content. With more than one such row, the
      lowest [id] is the result, so duplicate rows do not make the lookup fail.
   2. If there is none, INSERT .. ON CONFLICT DO NOTHING.
   3. If that inserted nothing, a different writer inserted the same content
      at the same time. SELECT it.

   When the table has a UNIQUE constraint or a unique index on the content,
   this is atomic: two writers cannot both insert. ON CONFLICT has no conflict
   target here, so it uses each unique index of the table, also an index on
   expressions. Without such a constraint the statements are still valid and
   the behaviour is that of [select_insert_into_cols]; thus the same code runs
   on a database before and after the migration that adds the constraint. *)
let find_or_insert_into_cols ~(table_name : string)
    ?(tannot : string -> string option = Fn.const None)
    ~(cols : string list * 'cols Caqti_type.t) () : ('cols, int) prepared =
  let select =
    sprintf "%s ORDER BY id LIMIT 1"
      (select_cols ~select:"id" ~table_name ~tannot ~cols:(fst cols) ())
  in
  let select_req = Caqti_request.Infix.(snd cols ->? Caqti_type.int) select in
  (* step 3: the row is there, so no row is an error *)
  let select_existing_req =
    Caqti_request.Infix.(snd cols ->! Caqti_type.int) select
  in
  let insert_req =
    Caqti_request.Infix.(snd cols ->? Caqti_type.int)
    @@ sprintf "%s ON CONFLICT DO NOTHING RETURNING id"
         (insert_values ~table_name ~tannot ~cols:(fst cols))
  in
  { run =
      (fun (module Conn : CONNECTION) (value : 'cols) ->
        let open Deferred.Result.Let_syntax in
        match%bind Conn.find_opt select_req value with
        | Some id ->
            return id
        | None -> (
            match%bind Conn.find_opt insert_req value with
            | Some id ->
                return id
            | None ->
                Conn.find select_existing_req value ) )
  }

(* A [text[]] query parameter. Every element is double-quoted and escaped, so
   any string (including [NULL], commas, braces, quotes, backslashes) round-trips
   unchanged. Parameter-only: decoding is not supported. *)
let text_array_param_typ : string list Caqti_type.t =
  let quote s =
    let buf = Buffer.create (String.length s + 2) in
    Buffer.add_char buf '"' ;
    String.iter s ~f:(fun c ->
        if Char.equal c '"' || Char.equal c '\\' then Buffer.add_char buf '\\' ;
        Buffer.add_char buf c ) ;
    Buffer.add_char buf '"' ;
    Buffer.contents buf
  in
  let encode xs =
    Ok (sprintf "{%s}" (String.concat ~sep:"," (List.map xs ~f:quote)))
  in
  let decode _ = Error "text_array_param_typ is parameter-only" in
  Caqti_type.custom ~encode ~decode Caqti_type.string

(* Insert [values] into the text column [col] of [table_name], ignoring
   conflicts, and return the (value, id) pairs of the matching rows. The whole
   batch is bound as one [text[]] parameter and expanded with [unnest], so it
   costs two round trips regardless of size, and no value enters the SQL text.
   The SQL depends only on [table_name] and [col], so both requests are built
   once, at staging. *)
let insert_multi_into_col ~(table_name : string) ~(col : string) () :
    (string list, (string * int) list) prepared =
  let insert_req =
    Caqti_request.Infix.(text_array_param_typ ->. Caqti_type.unit)
      (sprintf
         "INSERT INTO %s (%s) SELECT unnest(?::text[]) ON CONFLICT (%s) DO \
          NOTHING"
         table_name col col )
  in
  let select_req =
    Caqti_request.Infix.(text_array_param_typ ->* Caqti_type.(t2 string int))
      (sprintf "SELECT %s, id FROM %s WHERE %s = ANY(?::text[])" col table_name
         col )
  in
  { run =
      (fun (module Conn : CONNECTION) (values : string list) ->
        let open Deferred.Result.Let_syntax in
        let%bind () = Conn.exec insert_req values in
        Conn.collect_list select_req values )
  }

(* Like the [None] branch of [select_insert_into_cols]: always INSERT and return
   the new [returning] value. Performs NO content lookup/dedup, so it is safe for
   columns without a UNIQUE constraint or index (e.g. the unbounded int[]
   zkapp_events/zkapp_field_array.element_ids whose UNIQUE/index was dropped). *)
let insert_into_cols_returning ~(returning : string * 'r Caqti_type.t)
    ~(table_name : string) ?tannot ~(cols : string list * 'cols Caqti_type.t) ()
    : ('cols, 'r) prepared =
  let req =
    Caqti_request.Infix.(snd cols ->! snd returning)
    @@ insert_into_cols ~returning:(fst returning) ~table_name ?tannot
         ~cols:(fst cols) ()
  in
  { run = (fun (module Conn : CONNECTION) (value : 'cols) -> Conn.find req value)
  }

(* Like [insert_into_cols] but generates an upsert:
   INSERT INTO table (cols) VALUES (params)
   ON CONFLICT (on_conflict) DO UPDATE SET on_conflict = EXCLUDED.on_conflict
   RETURNING returning.
   The DO UPDATE is a no-op that returns the existing row's id when a conflict
   occurs, preventing UNIQUE violation errors under concurrent insertion. *)
let upsert_into_cols ~(on_conflict : string) ~(returning : string)
    ~(table_name : string) ?(tannot : string -> string option = Fn.const None)
    ~(cols : string list) () : string =
  insert_into_cols ~returning ~table_name ~tannot ~cols ~on_conflict ()

(* Upsert with ON CONFLICT, returning the id of either the newly inserted row
   or the existing row that caused the conflict. *)
let upsert_into_cols_returning ~(on_conflict : string)
    ~(returning : string * 'r Caqti_type.t) ~(table_name : string) ?tannot
    ~(cols : string list * 'cols Caqti_type.t) () : ('cols, 'r) prepared =
  let req =
    Caqti_request.Infix.(snd cols ->! snd returning)
    @@ upsert_into_cols ~on_conflict ~returning:(fst returning) ~table_name
         ?tannot ~cols:(fst cols) ()
  in
  { run = (fun (module Conn : CONNECTION) (value : 'cols) -> Conn.find req value)
  }

(* No-dedup insert of int arrays into the [int[]] column [col] of
   [table_name], returning the new ids in [values] order. There is NO
   ON CONFLICT and NO content SELECT-back, so it does not require a UNIQUE
   constraint and never deduplicates: identical inputs yield distinct rows. Used
   for zkapp_field_array.element_ids after its UNIQUE/index was dropped.

   Ids are reserved from [table_name]'s [id] sequence first and inserted
   explicitly, so the id-to-value mapping does not depend on the row order of
   [RETURNING]. Arrays are ragged, so each is bound as one [text[]] element and
   cast to [int[]] by the server. Two round trips regardless of size. *)
let insert_int_arrays_no_dedup ~(table_name : string) ~(col : string) () :
    (int array list, int list) prepared =
  let reserve_req =
    Caqti_request.Infix.(Caqti_type.int ->* Caqti_type.int)
      (sprintf
         "SELECT nextval(pg_get_serial_sequence('%s', 'id')) FROM \
          generate_series(1, ?)"
         table_name )
  in
  let insert_req =
    Caqti_request.Infix.(
      Caqti_type.(t2 array_int_typ text_array_param_typ) ->. Caqti_type.unit)
      (sprintf
         "INSERT INTO %s (id, %s) SELECT i, e::int[] FROM unnest(?::int[], \
          ?::text[]) AS u(i, e)"
         table_name col )
  in
  { run =
      (fun (module Conn : CONNECTION) (values : int array list) ->
        let open Deferred.Result.Let_syntax in
        match values with
        | [] ->
            return []
        | _ ->
            let%bind ids = Conn.collect_list reserve_req (List.length values) in
            let literals =
              List.map values ~f:(fun xs ->
                  Array.to_list xs |> List.map ~f:Int.to_string
                  |> String.concat ~sep:"," |> sprintf "{%s}" )
            in
            let%map () = Conn.exec insert_req (Array.of_list ids, literals) in
            ids )
  }

(** Unwrap a Caqti result, raising on error. [ctx] names the operation being
    performed and is prepended to the message. *)
let ok_exn ?ctx = function
  | Ok v ->
      v
  | Error msg ->
      failwithf "%sError querying db, error: %s"
        (Option.value_map ctx ~default:"" ~f:(sprintf "%s: "))
        (Caqti_error.show msg) ()

let query ~f pool =
  let%map res = Pool.use f pool in
  ok_exn res

(** functions to retrieve an item from the db, where the input has
    option type; the resulting option is converted to a suitable type
*)
let make_get_opt ~of_option ~f item_opt =
  let%map res_opt =
    Option.value_map item_opt ~default:(return None) ~f:(fun item ->
        let%map res = f item in
        Some (ok_exn res) )
  in
  of_option res_opt

(** convert options to Set or Keep for zkApps-related results *)
let get_zkapp_set_or_keep (item_opt : 'arg option)
    ~(f : 'arg -> ('res, _) Deferred.Result.t) :
    'res Zkapp_basic.Set_or_keep.t Deferred.t =
  make_get_opt ~of_option:Zkapp_basic.Set_or_keep.of_option ~f item_opt

(** convert options to Check or Ignore for zkApps-related results *)
let get_zkapp_or_ignore (item_opt : 'arg option)
    ~(f : 'arg -> ('res, _) Deferred.Result.t) :
    'res Zkapp_basic.Or_ignore.t Deferred.t =
  make_get_opt item_opt ~of_option:Zkapp_basic.Or_ignore.of_option ~f

let get_opt_item (arg_opt : 'arg option)
    ~(f : 'arg -> ('res, _) Deferred.Result.t) : 'res option Deferred.t =
  make_get_opt ~of_option:Fn.id ~f arg_opt
