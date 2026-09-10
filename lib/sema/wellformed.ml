open Liveoak_support
open Liveoak_frontend

(* A VarDecl in a nested block hoists to the
   enclosing body, so every declaration competes for the one namespace. The
   walk is pre-order, which is source order, so the earlier of two duplicates
   is the one reported as already declared. *)
let rec hoisted_decls (b : Ast.block) : Ast.var_decl list =
  b.bdecls @ hoisted_stmt_decls (Nonempty.to_list b.stmts)

and hoisted_stmt_decls stmts =
  List.concat_map
    (fun (s : Ast.stmt) ->
      match s.desc with
      | If (_, then_, else_) -> hoisted_decls then_ @ hoisted_decls else_
      | While (_, body) -> hoisted_decls body
      | Assign _ | CallStmt _ | Break | Return _ | Skip -> [])
    stmts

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
  check_stmt_breaks ~in_loop (Nonempty.to_list b.stmts)

and check_stmt_breaks ~in_loop stmts =
  List.iter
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
      | Assign _ | CallStmt _ | Return _ | Skip -> ())
    stmts

let rec returns (b : Ast.block) : bool =
  List.exists
    (fun (s : Ast.stmt) ->
      match s.desc with
      | Return _ -> true
      | If (_, then_, else_) -> returns then_ && returns else_
      | While _ | Assign _ | CallStmt _ | Break | Skip -> false)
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

(* LO-3 checks use only declaration and statement structure. Names and
   expression types are deliberately left to later passes. *)
let check_body_decls formals decls =
  List.iter
    (fun (f : Ast.formal) ->
      if f.fty = TVoid then
        Diag.errorf ~code:Error_code.E_FORMAL_TYPED_VOID ~loc:f.floc
          "formal parameter '%s' cannot have type void" f.fname)
    formals;
  List.iter
    (fun (d : Ast.var_decl) ->
      if d.vty = TVoid then
        Diag.errorf ~code:Error_code.E_WELL_FORMEDNESS_OTHER ~loc:d.dloc
          "local variables cannot have type void")
    decls;
  check_scope formals decls

let rec forbid_returns ~code ~context stmts =
  List.iter
    (fun (s : Ast.stmt) ->
      match s.desc with
      | Return _ ->
          Diag.errorf ~code ~loc:s.sloc "return is not allowed in %s" context
      | If (_, yes, no) ->
          forbid_returns ~code ~context (Nonempty.to_list yes.stmts);
          forbid_returns ~code ~context (Nonempty.to_list no.stmts)
      | While (_, body) ->
          forbid_returns ~code ~context (Nonempty.to_list body.stmts)
      | Assign _ | CallStmt _ | Break | Skip -> ())
    stmts

let check_constructor (c : Ast.constructor_decl) =
  (* check 1: well-formed formals *)
  check_body_decls c.ctor_formals
    (c.ctor_decls @ hoisted_stmt_decls c.ctor_stmts);
  (* check 2: nonempty block *)
  if Option.is_none c.ctor_delegate && c.ctor_stmts = [] then
    (* note that a delegate constructor is not included in ctor_stmts *)
    Diag.errorf ~code:Error_code.E_WELL_FORMEDNESS_OTHER ~loc:c.ctor_loc
      "constructor '%s' must contain a delegation or statement" c.ctor_name;
  (* check 3: well-formed breaks *)
  check_stmt_breaks ~in_loop:false c.ctor_stmts;
  (* check 4: no returns *)
  forbid_returns ~code:Error_code.E_RETURN_IN_CONSTRUCTOR
    ~context:"a constructor" c.ctor_stmts

let check_class (c : Ast.class_decl) =
  (* check 1: field names are unique, non-void *)
  let fields = Hashtbl.create 16 in
  List.iter
    (fun (d : Ast.var_decl) ->
      match d.vty = TVoid with
      | true ->
          Diag.errorf ~code:Error_code.E_FIELD_TYPED_VOID ~loc:d.dloc
            "fields cannot have type void"
      | false ->
          Nonempty.iter
            (fun (name, loc) ->
              match Hashtbl.find_opt fields name with
              | Some first ->
                  Diag.errorf ~code:Error_code.E_DUPLICATE_FIELD ~loc
                    "field '%s' is already declared (line %a)" name Loc.pp first
              | None -> Hashtbl.add fields name loc)
            d.names)
    c.fields;
  let constructors =
    Option.fold ~none:[] ~some:Nonempty.to_list c.constructors
  in
  (* check 2: constructor arities are unique *)
  let arities = Hashtbl.create 8 in
  List.iter
    (fun (ctor : Ast.constructor_decl) ->
      let arity = List.length ctor.ctor_formals in
      match Hashtbl.find_opt arities arity with
      | Some first ->
          Diag.errorf ~code:Error_code.E_DUPLICATE_CONSTRUCTOR_ARITY
            ~loc:ctor.ctor_loc
            "constructor '%s' of arity %d is already declared (line %a)"
            c.class_name arity Loc.pp first
      | None -> Hashtbl.add arities arity ctor.ctor_loc)
    constructors;
  (* check 3: well-formed methods *)
  check_method_names c.methods;
  (* check 4: well-formed constructors constructors *)
  List.iter check_constructor constructors;
  (* check 5: well-formed method bodies *)
  List.iter
    (fun (m : Ast.method_decl) ->
      check_body_decls m.formals (hoisted_decls m.body);
      check_breaks ~in_loop:false m.body;
      if m.ret = TVoid then
        forbid_returns ~code:Error_code.E_RETURN_IN_VOID_METHOD
          ~context:"a void method"
          (Nonempty.to_list m.body.stmts)
      else check_returns m)
    c.methods

let check_classes classes =
  let seen = Hashtbl.create 16 in
  List.iter
    (fun (c : Ast.class_decl) ->
      match Hashtbl.find_opt seen c.class_name with
      | Some first ->
          Diag.errorf ~code:Error_code.E_DUPLICATE_CLASS_NAME ~loc:c.class_loc
            "class '%s' is already declared (line %a)" c.class_name Loc.pp first
      | None -> Hashtbl.add seen c.class_name c.class_loc)
    classes;
  List.iter check_class classes

let run (program : Ast.t) : Ast.t =
  match program with
  | ClassProgram classes ->
      check_classes classes;
      program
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
