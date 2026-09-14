open Liveoak_sema
open Wasm
module String_map = Map.Make (String)

type t = string String_map.t
(** bytes -> label *)

let rec of_expr (e : Typed_ast.Expr.t) =
  match e.desc with
  | Lit (LString "") -> [] (* the runtime's LO_EMPTY_STRING *)
  | Lit (LString s) -> [ s ]
  | Lit (LInt _ | LBool _) | Var _ | This | Null -> []
  | New (_, actuals) -> List.concat_map of_expr actuals
  | MethodCall { receiver; actuals; _ } ->
      List.concat_map of_expr (receiver :: actuals)
  | Unary (_, x) | Cast (_, x) | InstanceOf (x, _) -> of_expr x
  | Binary (_, l, r) -> of_expr l @ of_expr r
  | Cond (c, a, b) -> of_expr c @ of_expr a @ of_expr b

let rec of_stmt (s : Typed_ast.Stmt.t) =
  match s.desc with
  | Assign (_, e) | Return e -> of_expr e
  | CallStmt { receiver; actuals; _ } ->
      List.concat_map of_expr (receiver :: actuals)
  | If (c, yes, no) -> of_expr c @ of_block yes @ of_block no
  | While (c, body) -> of_expr c @ of_block body
  | Break | Skip -> []

and of_block b = List.concat_map of_stmt (Liveoak_support.Nonempty.to_list b)

let of_class (c : Typed_ast.Class.t) =
  List.concat_map
    (fun (m : Typed_ast.Method.t) ->
      m.target.name
      :: (match m.body with Source b -> of_block b | Intrinsic _ -> []))
    c.methods
  @ List.concat_map
      (fun (k : Typed_ast.Constructor.t) ->
        Option.fold ~none:[]
          ~some:(fun (d : Typed_ast.Constructor.delegation) ->
            List.concat_map of_expr d.actuals)
          k.delegate
        @ List.concat_map of_stmt k.body)
      c.constructors

let of_program (Typed_ast.Program classes) =
  List.fold_left
    (fun pool bytes ->
      if String_map.mem bytes pool then pool
      else
        String_map.add bytes
          (".L.str." ^ Int.to_string (String_map.cardinal pool))
          pool)
    String_map.empty
    ([ "true"; "false"; "\n" ] @ List.concat_map of_class classes)

let push pool bytes =
  match String_map.find_opt bytes pool with
  | Some label ->
      [
        "i32.const " ^ label; "i32.const " ^ Int.to_string (String.length bytes);
      ]
  | None ->
      invalid_arg ("Literals.push: unknown literal " ^ String.escaped bytes)

let data pool =
  List.map
    (fun (bytes, symbol) ->
      { Data.symbol; section = Rodata; contents = [ Bytes bytes ] })
    (String_map.bindings pool)
