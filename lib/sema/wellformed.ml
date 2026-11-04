open Liveoak_support
open Liveoak_frontend

(* A VarDecl in a nested block hoists to the
   enclosing body, so every declaration competes for the one namespace. The
   walk is pre-order, which is source order, so the earlier of two duplicates
   is the one reported as already declared. *)
let rec hoisted_decls (b : Ast.Stmt.block) : Ast.Var_decl.t list =
  b.decls @ hoisted_stmt_decls (Nonempty.to_list b.stmts)

and hoisted_stmt_decls stmts =
  List.concat_map
    (fun (s : Ast.Stmt.t) ->
      match s.desc with
      | If (_, then_, else_) -> hoisted_decls then_ @ hoisted_decls else_
      | While (_, body) -> hoisted_decls body
      | Assign _ | CallStmt _ | SuperCallStmt _ | Break | Return _ | Yield _
      | Receive _ | Skip ->
          [])
    stmts

(* No name may be declared twice in the same scope. Formals share the body's
   one namespace; a local colliding with a formal gets its specific code. *)
let check_scope (formals : Ast.Formal.t list) (decls : Ast.Var_decl.t list) :
    unit =
  let seen = Hashtbl.create 16 in
  List.iter
    (fun (f : Ast.Formal.t) ->
      match Hashtbl.find_opt seen f.name with
      | Some (first_loc, _) ->
          Diag.errorf ~code:Error_code.E_WELL_FORMEDNESS_OTHER ~loc:f.loc
            "formal parameter '%s' is already declared (line %a)" f.name Loc.pp
            first_loc
      | None -> Hashtbl.add seen f.name (f.loc, `Formal))
    formals;
  List.iter
    (fun (d : Ast.Var_decl.t) ->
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

let rec check_breaks ~(in_loop : bool) (b : Ast.Stmt.block) : unit =
  check_stmt_breaks ~in_loop (Nonempty.to_list b.stmts)

and check_stmt_breaks ~in_loop stmts =
  List.iter
    (fun (s : Ast.Stmt.t) ->
      match s.desc with
      | Ast.Stmt.Break ->
          if not in_loop then
            Diag.errorf ~code:Error_code.E_BREAK_OUTSIDE_LOOP ~loc:s.loc
              "'break' has no enclosing 'while' loop"
      | If (_, then_, else_) ->
          check_breaks ~in_loop then_;
          check_breaks ~in_loop else_
      | While (_, body) -> check_breaks ~in_loop:true body
      | Assign _ | CallStmt _ | SuperCallStmt _ | Return _ | Yield _ | Receive _
      | Skip ->
          ())
    stmts

let rec returns (b : Ast.Stmt.block) : bool =
  List.exists
    (fun (s : Ast.Stmt.t) ->
      match s.desc with
      | Return _ -> true
      | If (_, then_, else_) -> returns then_ && returns else_
      | While _ | Assign _ | CallStmt _ | SuperCallStmt _ | Break | Yield _
      | Receive _ | Skip ->
          false)
    (Nonempty.to_list b.stmts)

let check_returns (m : Ast.Method.t) : unit =
  if not (returns m.body) then
    Diag.errorf ~code:Error_code.E_RETURN_MISSING ~loc:m.loc
      "method '%s' can reach the end of its body without returning" m.name

let check_method_names (methods : Ast.Method.t list) : unit =
  let seen = Hashtbl.create 16 in
  List.iter
    (fun (m : Ast.Method.t) ->
      match Hashtbl.find_opt seen m.name with
      | Some first_loc ->
          Diag.errorf ~code:Error_code.E_DUPLICATE_METHOD ~loc:m.loc
            "method '%s' is already declared (line %a)" m.name Loc.pp first_loc
      | None -> Hashtbl.add seen m.name m.loc)
    methods

(* LO-3 checks use only declaration and statement structure. Names and
   expression types are deliberately left to later passes. *)
let check_body_decls formals decls =
  List.iter
    (fun (f : Ast.Formal.t) ->
      if Ty.equal f.ty Void then
        Diag.errorf ~code:Error_code.E_FORMAL_TYPED_VOID ~loc:f.loc
          "formal parameter '%s' cannot have type void" f.name)
    formals;
  List.iter
    (fun (d : Ast.Var_decl.t) ->
      if Ty.equal d.ty Void then
        Diag.errorf ~code:Error_code.E_WELL_FORMEDNESS_OTHER ~loc:d.loc
          "local variables cannot have type void")
    decls;
  check_scope formals decls

let rec forbid_returns ~code ~context stmts =
  List.iter
    (fun (s : Ast.Stmt.t) ->
      match s.desc with
      | Return _ ->
          Diag.errorf ~code ~loc:s.loc "return is not allowed in %s" context
      | If (_, yes, no) ->
          forbid_returns ~code ~context (Nonempty.to_list yes.stmts);
          forbid_returns ~code ~context (Nonempty.to_list no.stmts)
      | While (_, body) ->
          forbid_returns ~code ~context (Nonempty.to_list body.stmts)
      | Assign _ | CallStmt _ | SuperCallStmt _ | Break | Yield _ | Receive _
      | Skip ->
          ())
    stmts

let check_constructor (c : Ast.Constructor.t) =
  (* check 1: well-formed formals *)
  check_body_decls c.formals (c.decls @ hoisted_stmt_decls c.stmts);
  (* check 2: nonempty block *)
  if Option.is_none c.delegate && c.stmts = [] then
    (* note that a delegate constructor is not included in stmts *)
    Diag.errorf ~code:Error_code.E_WELL_FORMEDNESS_OTHER ~loc:c.loc
      "constructor '%s' must contain a delegation or statement" c.name;
  (* check 3: well-formed breaks *)
  check_stmt_breaks ~in_loop:false c.stmts;
  (* check 4: no returns *)
  forbid_returns ~code:Error_code.E_RETURN_IN_CONSTRUCTOR
    ~context:"a constructor" c.stmts

let check_class (c : Ast.Class.t) =
  (* check 1: field names are unique, non-void *)
  let fields = Hashtbl.create 16 in
  List.iter
    (fun (d : Ast.Var_decl.t) ->
      match Ty.equal d.ty Void with
      | true ->
          Diag.errorf ~code:Error_code.E_FIELD_TYPED_VOID ~loc:d.loc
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
    (fun (ctor : Ast.Constructor.t) ->
      let arity = List.length ctor.formals in
      match Hashtbl.find_opt arities arity with
      | Some first ->
          Diag.errorf ~code:Error_code.E_DUPLICATE_CONSTRUCTOR_ARITY
            ~loc:ctor.loc
            "constructor '%s' of arity %d is already declared (line %a)" c.name
            arity Loc.pp first
      | None -> Hashtbl.add arities arity ctor.loc)
    constructors;
  (* check 3: well-formed methods *)
  check_method_names c.methods;
  (* check 4: well-formed constructors constructors *)
  List.iter check_constructor constructors;
  (* check 5: well-formed method bodies *)
  List.iter
    (fun (m : Ast.Method.t) ->
      check_body_decls m.formals (hoisted_decls m.body);
      check_breaks ~in_loop:false m.body;
      if Ty.equal m.ret Void then
        forbid_returns ~code:Error_code.E_RETURN_IN_VOID_METHOD
          ~context:"a void method"
          (Nonempty.to_list m.body.stmts)
      else
        match m.ret with
        | Ty.Gen _ ->
            forbid_returns ~code:Error_code.E_RETURN_IN_GENERATOR
              ~context:"a generator"
              (Nonempty.to_list m.body.stmts)
        | _ -> check_returns m)
    c.methods

let check_classes classes =
  let seen = Hashtbl.create 16 in
  List.iter
    (fun (c : Ast.Class.t) ->
      match Hashtbl.find_opt seen c.name with
      | Some first ->
          Diag.errorf ~code:Error_code.E_DUPLICATE_CLASS_NAME ~loc:c.loc
            "class '%s' is already declared (line %a)" c.name Loc.pp first
      | None -> Hashtbl.add seen c.name c.loc)
    classes;
  List.iter check_class classes

(* Validate generator types and yield contexts before ordinary return checks. *)
let rec check_gen_ty ~loc = function
  | Ty.Gen { input; output } ->
      if
        Ty.equal output Void
        || Option.fold ~none:false ~some:(fun t -> Ty.equal t Void) input
      then
        Diag.errorf ~code:Error_code.E_GEN_OF_VOID ~loc
          "generator input and output types cannot be void";
      Option.iter (check_gen_ty ~loc) input;
      check_gen_ty ~loc output
  | _ -> ()

let rec check_gen_expr (e : Ast.Expr.t) =
  match e.desc with
  | Lit _ | Var _ | This | Null -> ()
  | New (_, args) | SuperCall (_, args) -> List.iter check_gen_expr args
  | MethodCall (receiver, _, args) -> List.iter check_gen_expr (receiver :: args)
  | Unary (_, e) | InstanceOf (e, _) -> check_gen_expr e
  | Binary (_, l, r) -> List.iter check_gen_expr [ l; r ]
  | Cond (c, a, b) -> List.iter check_gen_expr [ c; a; b ]
  | Cast (ty, e) ->
      check_gen_ty ~loc:e.loc ty;
      check_gen_expr e

let check_gen_decl (d : Ast.Var_decl.t) = check_gen_ty ~loc:d.loc d.ty
let check_gen_formal (f : Ast.Formal.t) = check_gen_ty ~loc:f.loc f.ty

(* The input type of the generator a yield sits in; [ret] is the enclosing
   method's return type, [None] in a constructor. *)
let generator_input ~loc ret =
  match ret with
  | Some (Ty.Gen { input; _ }) -> input
  | _ ->
      Diag.errorf ~code:Error_code.E_YIELD_OUTSIDE_GENERATOR ~loc
        "yield is only allowed in a generator method"

let rec check_gen_stmt ret (s : Ast.Stmt.t) =
  match s.desc with
  | Yield e ->
      ignore (generator_input ~loc:s.loc ret);
      check_gen_expr e
  | Receive (_, e) ->
      if Option.is_none (generator_input ~loc:s.loc ret) then
        Diag.errorf ~code:Error_code.E_RECEIVE_WITHOUT_INPUT ~loc:s.loc
          "receiving a sent value requires gen (S) T";
      check_gen_expr e
  | Assign (_, e) | Return e -> check_gen_expr e
  | CallStmt (receiver, _, args) -> List.iter check_gen_expr (receiver :: args)
  | SuperCallStmt (_, args) -> List.iter check_gen_expr args
  | If (c, yes, no) ->
      check_gen_expr c;
      check_gen_block ret yes;
      check_gen_block ret no
  | While (c, body) ->
      check_gen_expr c;
      check_gen_block ret body
  | Break | Skip -> ()

and check_gen_block ret (b : Ast.Stmt.block) =
  List.iter check_gen_decl b.decls;
  Nonempty.iter (check_gen_stmt ret) b.stmts

let check_generators (c : Ast.Class.t) =
  List.iter check_gen_decl c.fields;
  Option.iter
    (Nonempty.iter (fun (ctor : Ast.Constructor.t) ->
         List.iter check_gen_formal ctor.formals;
         List.iter check_gen_decl ctor.decls;
         Option.iter
           (function
             | Ast.Constructor.This args | Super args ->
                 List.iter check_gen_expr args)
           ctor.delegate;
         List.iter (check_gen_stmt None) ctor.stmts))
    c.constructors;
  List.iter
    (fun (m : Ast.Method.t) ->
      check_gen_ty ~loc:m.loc m.ret;
      List.iter check_gen_formal m.formals;
      check_gen_block (Some m.ret) m.body)
    c.methods

let run (Ast.ClassProgram classes as program : Ast.t) : Ast.t =
  List.iter check_generators classes;
  check_classes classes;
  program

let pass : (Ast.t, Ast.t) Pass.t =
  Pass.make ~name:"wellformed" ~sentinel:Error_code.E_WELL_FORMEDNESS_OTHER
    ~pp:Ast_printer.dump ~pp_in:Ast_printer.dump run
