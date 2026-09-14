open Liveoak_sema
open Wasm
module Layout = Liveoak_ir.Layout
module String_map = Map.Make (String)

type t = {
  layout : Layout.t;
  literals : string String_map.t;  (** bytes -> label *)
  frames : Frame.t String_map.t;  (** by function symbol *)
}

let layout memory = memory.layout

(* ---- literals ---- *)

let rec strings_of_expr (e : Typed_ast.Expr.t) =
  match e.desc with
  | Lit (LString "") -> [] (* the runtime's LO_EMPTY_STRING *)
  | Lit (LString s) -> [ s ]
  | Lit (LInt _ | LBool _) | Var _ | This | Null -> []
  | New (_, actuals) -> List.concat_map strings_of_expr actuals
  | MethodCall { receiver; actuals; _ } ->
      List.concat_map strings_of_expr (receiver :: actuals)
  | Unary (_, x) | Cast (_, x) | InstanceOf (x, _) -> strings_of_expr x
  | Binary (_, l, r) -> strings_of_expr l @ strings_of_expr r
  | Cond (c, a, b) -> strings_of_expr c @ strings_of_expr a @ strings_of_expr b

let rec strings_of_stmt (s : Typed_ast.Stmt.t) =
  match s.desc with
  | Assign (_, e) | Return e -> strings_of_expr e
  | CallStmt { receiver; actuals; _ } ->
      List.concat_map strings_of_expr (receiver :: actuals)
  | If (c, yes, no) ->
      strings_of_expr c @ strings_of_block yes @ strings_of_block no
  | While (c, body) -> strings_of_expr c @ strings_of_block body
  | Break | Skip -> []

and strings_of_block b =
  List.concat_map strings_of_stmt (Liveoak_support.Nonempty.to_list b)

let strings_of_class (c : Typed_ast.Class.t) =
  List.concat_map
    (fun (m : Typed_ast.Method.t) ->
      m.target.name
      ::
      (match m.body with
      | Source b -> strings_of_block b
      | Intrinsic _ -> []))
    c.methods
  @ List.concat_map
      (fun (k : Typed_ast.Constructor.t) ->
        Option.fold ~none:[]
          ~some:(fun (d : Typed_ast.Constructor.delegation) ->
            List.concat_map strings_of_expr d.actuals)
          k.delegate
        @ List.concat_map strings_of_stmt k.body)
      c.constructors

let literal memory bytes =
  match String_map.find_opt bytes memory.literals with
  | Some label ->
      [
        "i32.const " ^ label; "i32.const " ^ Int.to_string (String.length bytes);
      ]
  | None ->
      invalid_arg ("Memory.literal: unknown literal " ^ String.escaped bytes)

let literals memory =
  List.map
    (fun (bytes, symbol) ->
      { Data.symbol; section = Rodata; contents = [ Bytes bytes ] })
    (String_map.bindings memory.literals)

(* ---- frames ---- *)

let frame memory symbol =
  match String_map.find_opt symbol memory.frames with
  | Some frame -> frame
  | None -> invalid_arg ("Memory.frame: no function " ^ symbol)

let frames_of_class (c : Typed_ast.Class.t) =
  List.map
    (fun (m : Typed_ast.Method.t) ->
      ( Abi_constants.method_symbol ~owner:c.name m.target.name,
        Frame.of_method m ))
    c.methods
  @ List.map
      (fun (k : Typed_ast.Constructor.t) ->
        ( Abi_constants.constructor_symbol ~owner:c.name (List.length k.formals),
          Frame.of_constructor k ))
      c.constructors

let of_program (Typed_ast.Program classes, layout) =
  let literals =
    List.fold_left
      (fun pool bytes ->
        if String_map.mem bytes pool then pool
        else
          String_map.add bytes
            (".L.str." ^ Int.to_string (String_map.cardinal pool))
            pool)
      String_map.empty
      ([ "true"; "false"; "\n" ] @ List.concat_map strings_of_class classes)
  in
  let constructor, _ = Layout.entry layout in
  let frames =
    List.fold_left
      (fun frames (symbol, frame) -> String_map.add symbol frame frames)
      String_map.empty
      (("lo.start", Frame.of_entry constructor)
      :: List.concat_map frames_of_class classes)
  in
  { layout; literals; frames }
