open Liveoak_support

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

let run (Ast.Program { decls; block } as program : Ast.t) : Ast.t =
  check_scope (decls @ block.bdecls);
  program

let pass : (Ast.t, Ast.t) Pass.t =
  Pass.make ~name:"wellformed" ~sentinel:Error_code.E_WELL_FORMEDNESS_OTHER
    ~pp:Ast_printer.dump ~pp_in:Ast_printer.dump run
