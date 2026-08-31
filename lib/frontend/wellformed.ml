open Liveoak_support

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
        | Assign _ | Break | Skip -> [])
      (Nonempty.to_list b.stmts)

(* No name may be declared twice in the same scope. *)
let check_scope (decls : Ast.var_decl list) : unit =
  let seen = Hashtbl.create 16 in
  List.iter
    (fun (d : Ast.var_decl) ->
      Nonempty.iter
        (fun (name, loc) ->
          match Hashtbl.find_opt seen name with
          | Some first_loc ->
              Diag.errorf ~code:Error_code.E_WELL_FORMEDNESS_OTHER ~loc
                "variable '%s' is already declared in this scope (line %a)" name
                Loc.pp first_loc
          | None -> Hashtbl.add seen name loc)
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
      | Assign _ | Skip -> ())
    b.stmts

let run (Ast.Program { decls; block } as program : Ast.t) : Ast.t =
  check_scope (decls @ hoisted_decls block);
  check_breaks ~in_loop:false block;
  program

let pass : (Ast.t, Ast.t) Pass.t =
  Pass.make ~name:"wellformed" ~sentinel:Error_code.E_WELL_FORMEDNESS_OTHER
    ~pp:Ast_printer.dump ~pp_in:Ast_printer.dump run
