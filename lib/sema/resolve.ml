open Liveoak_support
open Liveoak_frontend

let collect_funcs (methods : Ast.method_decl list) : Symtab.t =
  List.fold_left
    (fun st (m : Ast.method_decl) ->
      Symtab.add_func st m.mname
        {
          Symtab.formals = List.map (fun (f : Ast.formal) -> f.fty) m.formals;
          ret = m.ret;
          floc = m.mloc;
        })
    Symtab.empty methods

let check_ty (_ : Ast.ty) : unit = ()

(* Slots are numbered across formals and hoisted locals as one frame. *)
let scope_of_body (m : Ast.method_decl) : Symtab.scope =
  let bind kind (sc, slot) (name, ty, loc) =
    check_ty ty;
    (Symtab.bind sc name { Symtab.kind; slot; ty; loc }, slot + 1)
  in
  let formals =
    List.map (fun (f : Ast.formal) -> (f.fname, f.fty, f.floc)) m.formals
  in
  let locals =
    List.concat_map
      (fun (d : Ast.var_decl) ->
        List.map
          (fun (name, loc) -> (name, d.vty, loc))
          (Nonempty.to_list d.names))
      (Wellformed.hoisted_decls m.body)
  in
  let acc =
    List.fold_left (bind Symtab.Formal) (Symtab.empty_scope, 0) formals
  in
  fst (List.fold_left (bind Symtab.Local) acc locals)

let resolve_var (sc : Symtab.scope) ~(loc : Loc.t) (name : string) : unit =
  if Option.is_none (Symtab.lookup_var sc name) then
    Diag.errorf ~code:Error_code.E_UNKNOWN_VARIABLE ~loc
      "variable '%s' is not declared" name

let rec resolve_expr (st : Symtab.t) (sc : Symtab.scope) (e : Ast.expr) : unit =
  match e.desc with
  | Lit _ -> ()
  | Var x -> resolve_var sc ~loc:e.eloc x
  | Call (f, args) ->
      if Option.is_none (Symtab.lookup_func st f) then
        Diag.errorf ~code:Error_code.E_UNKNOWN_METHOD ~loc:e.eloc
          "method '%s' is not declared" f;
      List.iter (resolve_expr st sc) args
  | This | Null | New _ | MethodCall _ ->
      Diag.errorf ~code:Error_code.E_NAME_RESOLUTION_OTHER ~loc:e.eloc
        "LO-3 name resolution is not implemented"
  | Unary (_, e) -> resolve_expr st sc e
  | Binary (_, l, r) ->
      resolve_expr st sc l;
      resolve_expr st sc r
  | Cond (c, a, b) ->
      resolve_expr st sc c;
      resolve_expr st sc a;
      resolve_expr st sc b

let rec resolve_stmt (st : Symtab.t) (sc : Symtab.scope) (s : Ast.stmt) : unit =
  match s.desc with
  | Assign (x, e) ->
      resolve_var sc ~loc:s.sloc x;
      resolve_expr st sc e
  | If (c, then_, else_) ->
      resolve_expr st sc c;
      resolve_block st sc then_;
      resolve_block st sc else_
  | While (c, body) ->
      resolve_expr st sc c;
      resolve_block st sc body
  | Return e -> resolve_expr st sc e
  | CallStmt _ | ThisCtor _ ->
      Diag.errorf ~code:Error_code.E_NAME_RESOLUTION_OTHER ~loc:s.sloc
        "LO-3 name resolution is not implemented"
  | Break | Skip -> ()

(* Declarations were hoisted into [sc] already; only the statements remain. *)
and resolve_block (st : Symtab.t) (sc : Symtab.scope) (b : Ast.block) : unit =
  Nonempty.iter (resolve_stmt st sc) b.stmts

let run (program : Ast.t) : Ast.t * Symtab.t =
  let methods =
    match program with
    | Ast.Program methods -> methods
    | ClassProgram _ ->
        Diag.errorf ~code:Error_code.E_NAME_RESOLUTION_OTHER
          "LO-3 name resolution is not implemented"
  in
  let st = collect_funcs methods in
  let st =
    List.fold_left
      (fun st (m : Ast.method_decl) ->
        check_ty m.ret;
        let sc = scope_of_body m in
        resolve_block st sc m.body;
        Symtab.add_body st (Symtab.key_of_method m) sc)
      st methods
  in
  (program, st)

let pass : (Ast.t, Ast.t * Symtab.t) Pass.t =
  Pass.make ~name:"resolve" ~sentinel:Error_code.E_NAME_RESOLUTION_OTHER
    ~pp:(fun ppf (_, st) -> Symtab.dump ppf st)
    ~pp_in:Ast_printer.dump run
