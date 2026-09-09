open Liveoak_support
open Liveoak_frontend

(* A VarDecl in a nested block hoists to the
   enclosing body, so every declaration competes for the one namespace. The
   walk is pre-order, which is source order, so the earlier of two duplicates
   is the one reported as already declared. *)
let rec hoisted_decls (b : Ast.block) : Ast.var_decl list =
  b.bdecls
  @ List.concat_map
      (fun (s : Ast.stmt) ->
        match s.desc with
        | If (_, then_, else_) -> hoisted_decls then_ @ hoisted_decls else_
        | While (_, body) -> hoisted_decls body
        | Assign _ | CallStmt _ | ThisCtor _ | Break | Return _ | Skip -> [])
      (Nonempty.to_list b.stmts)

(* No name may be declared twice in the same scope. Formals share the body's
   one namespace; a local colliding with a formal gets its specific code. *)
let check_scope (formals : Ast.formal list) (decls : Ast.var_decl list) : unit =
  let seen = Hashtbl.create 16 in
  List.iter
    (fun (f : Ast.formal) ->
      match Hashtbl.find_opt seen f.fname with
      | Some (first_loc, _) ->
          Diag.errorf ~code:Error_code.E_WELL_FORMEDNESS_OTHER ~loc:f.floc
            "formal parameter '%s' is already declared (line %a)" f.fname Loc.pp
            first_loc
      | None -> Hashtbl.add seen f.fname (f.floc, `Formal))
    formals;
  List.iter
    (fun (d : Ast.var_decl) ->
      Nonempty.iter
        (fun (name, loc) ->
          match Hashtbl.find_opt seen name with
          | Some (first_loc, `Formal) ->
              Diag.errorf ~code:Error_code.E_LOCAL_SHADOWS_FORMAL ~loc
                "variable '%s' redeclares a formal parameter (line %a)" name
                Loc.pp first_loc
          | Some (first_loc, `Local) ->
              Diag.errorf ~code:Error_code.E_DUPLICATE_LOCAL ~loc
                "variable '%s' is already declared in this scope (line %a)" name
                Loc.pp first_loc
          | None -> Hashtbl.add seen name (loc, `Local))
        d.names)
    decls

let rec check_breaks ~(in_loop : bool) (b : Ast.block) : unit =
  Nonempty.iter
    (fun (s : Ast.stmt) ->
      match s.desc with
      | Ast.Break ->
          if not in_loop then
            Diag.errorf ~code:Error_code.E_BREAK_OUTSIDE_LOOP ~loc:s.sloc
              "'break' has no enclosing 'while' loop"
      | If (_, then_, else_) ->
          check_breaks ~in_loop then_;
          check_breaks ~in_loop else_
      | While (_, body) -> check_breaks ~in_loop:true body
      | Assign _ | CallStmt _ | ThisCtor _ | Return _ | Skip -> ())
    b.stmts

let rec returns (b : Ast.block) : bool =
  List.exists
    (fun (s : Ast.stmt) ->
      match s.desc with
      | Return _ -> true
      | If (_, then_, else_) -> returns then_ && returns else_
      | While _ | Assign _ | CallStmt _ | ThisCtor _ | Break | Skip -> false)
    (Nonempty.to_list b.stmts)

let check_returns (m : Ast.method_decl) : unit =
  if not (returns m.body) then
    Diag.errorf ~code:Error_code.E_RETURN_MISSING ~loc:m.mloc
      "method '%s' can reach the end of its body without returning" m.mname

let check_method_names (methods : Ast.method_decl list) : unit =
  let seen = Hashtbl.create 16 in
  List.iter
    (fun (m : Ast.method_decl) ->
      match Hashtbl.find_opt seen m.mname with
      | Some first_loc ->
          Diag.errorf ~code:Error_code.E_DUPLICATE_METHOD ~loc:m.mloc
            "method '%s' is already declared (line %a)" m.mname Loc.pp first_loc
      | None -> Hashtbl.add seen m.mname m.mloc)
    methods

let run (program : Ast.t) : Ast.t =
  match program with
  | ClassProgram _ -> program
  | Program methods ->
      check_method_names methods;
      List.iter
        (fun (m : Ast.method_decl) ->
          check_scope m.formals (hoisted_decls m.body);
          check_breaks ~in_loop:false m.body;
          check_returns m)
        methods;
      program

let pass : (Ast.t, Ast.t) Pass.t =
  Pass.make ~name:"wellformed" ~sentinel:Error_code.E_WELL_FORMEDNESS_OTHER
    ~pp:Ast_printer.dump ~pp_in:Ast_printer.dump run
