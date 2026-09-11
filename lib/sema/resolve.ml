open Liveoak_support
open Liveoak_frontend

(* LO-3 resolves declarations and storage here; receiver-dependent method
   lookup is deferred until expression types are known. *)
let reject_reserved_var ~loc name =
  if Option.is_some (Symtab.Global.find name) then
    Diag.errorf ~code:Error_code.E_RESERVED_VARIABLE_NAME ~loc
      "variable name '%s' is reserved by the preamble" name

let class_scope st ~loc name =
  match Symtab.get_class st ~name with
  | Some scope -> scope
  | None ->
      Diag.errorf ~code:Error_code.E_UNKNOWN_CLASS ~loc
        "class '%s' is not declared" name

let check_class_ty st ~loc = function
  | Ast.TClass name -> ignore (class_scope st ~loc name : Symtab.Class_scope.t)
  | TInt | TBool | TString | TVoid -> ()

let explicit_constructors (c : Ast.class_decl) =
  Option.fold ~none:[] ~some:Nonempty.to_list c.constructors

(* Stage 1: register every class and member signature before looking up types. *)
let collect_class st (c : Ast.class_decl) =
  if c.class_name = "Input" || c.class_name = "Output" then
    Diag.errorf ~code:Error_code.E_RESERVED_CLASS_NAME ~loc:c.class_loc
      "class name '%s' is reserved by the preamble" c.class_name;
  let scope, _ =
    List.fold_left
      (fun (scope, index) (d : Ast.var_decl) ->
        Nonempty.to_list d.names
        |> List.fold_left
             (fun (scope, index) (name, loc) ->
               let field = Symtab.Field.create ~index ~ty:d.vty ~loc in
               ( Symtab.Class_scope.add_field scope ~field_name:name field,
                 index + 1 ))
             (scope, index))
      (Symtab.Class_scope.empty, 0)
      c.fields
  in
  let scope =
    List.fold_left
      (fun scope (m : Ast.method_decl) ->
        let signature =
          Symtab.Method_sig.create ~owner:c.class_name
            ~formals:(List.map (fun (f : Ast.formal) -> f.fty) m.formals)
            ~ret:m.ret ~loc:m.mloc
        in
        Symtab.Class_scope.add_method scope ~name:m.mname ~signature
          ~scope:Symtab.Method_scope.empty)
      scope c.methods
  in
  let scope =
    match c.constructors with
    | None ->
        let formals =
          List.map
            (fun (_, (f : Symtab.Field.t)) -> f.ty)
            (Symtab.Class_scope.get_fields scope)
        in
        Symtab.Class_scope.add_constructor scope ~formals ~loc:c.class_loc
    | Some ctors ->
        List.fold_left
          (fun scope (ctor : Ast.constructor_decl) ->
            Symtab.Class_scope.add_constructor scope
              ~formals:
                (List.map (fun (f : Ast.formal) -> f.fty) ctor.ctor_formals)
              ~loc:ctor.ctor_loc)
          scope (Nonempty.to_list ctors)
  in
  Symtab.add_class st ~name:c.class_name ~loc:c.class_loc scope

let scope_of_body st formals decls =
  let bind kind (scope, slot) (name, ty, loc) =
    reject_reserved_var ~loc name;
    check_class_ty st ~loc ty;
    let binding = Symtab.Binding.create ~kind ~slot ~ty ~loc in
    (Symtab.Method_scope.add_binding scope ~var_name:name binding, slot + 1)
  in
  let formals =
    List.map (fun (f : Ast.formal) -> (f.fname, f.fty, f.floc)) formals
  in
  let locals =
    List.concat_map
      (fun (d : Ast.var_decl) ->
        List.map
          (fun (name, loc) -> (name, d.vty, loc))
          (Nonempty.to_list d.names))
      decls
  in
  let state =
    List.fold_left
      (bind Symtab.Binding.Formal)
      (Symtab.Method_scope.empty, 0)
      formals
  in
  fst (List.fold_left (bind Symtab.Binding.Local) state locals)

(* Stage 2: validate declared types and build each method/constructor frame. *)
let collect_scopes st (c : Ast.class_decl) =
  let scope = class_scope st ~loc:c.class_loc c.class_name in
  List.iter
    (fun (name, (f : Symtab.Field.t)) ->
      reject_reserved_var ~loc:f.loc name;
      check_class_ty st ~loc:f.loc f.ty)
    (Symtab.Class_scope.get_fields scope);
  let scope =
    List.fold_left
      (fun scope (ctor : Ast.constructor_decl) ->
        let body_scope =
          scope_of_body st ctor.ctor_formals
            (ctor.ctor_decls @ Wellformed.hoisted_stmt_decls ctor.ctor_stmts)
        in
        Symtab.Class_scope.set_constructor_scope scope
          ~arity:(List.length ctor.ctor_formals)
          body_scope)
      scope (explicit_constructors c)
  in
  let scope =
    List.fold_left
      (fun scope (m : Ast.method_decl) ->
        check_class_ty st ~loc:m.mloc m.ret;
        let body_scope =
          scope_of_body st m.formals (Wellformed.hoisted_decls m.body)
        in
        let signature =
          Option.get (Symtab.Class_scope.get_method_sig scope ~name:m.mname)
        in
        Symtab.Class_scope.add_method scope ~name:m.mname ~signature
          ~scope:body_scope)
      scope c.methods
  in
  Symtab.add_class st ~name:c.class_name ~loc:c.class_loc scope

(* Stage 3: resolve body names and constructor targets. Method lookup waits
   for the receiver type in the typechecking pass. *)
let resolve_var st ~owner ~scope ~loc name =
  if Option.is_none (Symtab.lookup_instance st ~owner ~scope ~name) then
    Diag.errorf ~code:Error_code.E_UNKNOWN_VARIABLE ~loc
      "variable '%s' is not declared" name

let rec resolve_expr st ~owner ~scope (e : Ast.expr) =
  let expr = resolve_expr st ~owner ~scope in
  match e.desc with
  | Lit _ | Null -> ()
  | This -> () (* Every LO-3 body has an enclosing class instance. *)
  | Var name -> resolve_var st ~owner ~scope ~loc:e.eloc name
  | New (name, args) ->
      let target = class_scope st ~loc:e.eloc name in
      let arity = List.length args in
      if Option.is_none (Symtab.Class_scope.get_constructor_sig target ~arity)
      then
        Diag.errorf ~code:Error_code.E_ARITY_MISMATCH ~loc:e.eloc
          "class '%s' has no constructor of arity %d" name arity;
      List.iter expr args
  | MethodCall (receiver, _, args) ->
      expr receiver;
      List.iter expr args
  | Unary (_, e) -> expr e
  | Binary (_, l, r) ->
      expr l;
      expr r
  | Cond (c, yes, no) ->
      expr c;
      expr yes;
      expr no
  | Call _ ->
      Diag.errorf ~code:Error_code.E_NAME_RESOLUTION_OTHER ~loc:e.eloc
        "LO-3 method calls require an object receiver"

let rec resolve_stmt st ~owner ~scope (s : Ast.stmt) =
  let expr = resolve_expr st ~owner ~scope in
  let block (b : Ast.block) =
    Nonempty.iter (resolve_stmt st ~owner ~scope) b.stmts
  in
  match s.desc with
  | Assign (name, value) ->
      resolve_var st ~owner ~scope ~loc:s.sloc name;
      expr value
  | CallStmt (receiver, _, args) ->
      expr receiver;
      List.iter expr args
  | If (c, yes, no) ->
      expr c;
      block yes;
      block no
  | While (c, body) ->
      expr c;
      block body
  | Return value -> expr value
  | Break | Skip -> ()

let check_delegation_cycles owner scope =
  let states = Hashtbl.create 8 in
  let rec visit path arity =
    match Hashtbl.find_opt states arity with
    | Some `Done -> ()
    | _ ->
        Hashtbl.replace states arity `Visiting;
        let path = arity :: path in
        (match Symtab.Class_scope.get_delegation scope ~arity with
        | None -> ()
        | Some target ->
            if Hashtbl.find_opt states target = Some `Visiting then
              let signature =
                Option.get (Symtab.Class_scope.get_constructor_sig scope ~arity)
              in
              let chain =
                List.rev path @ [ target ]
                |> List.map string_of_int |> String.concat " -> "
              in
              Diag.errorf ~code:Error_code.E_DELEGATION_CYCLE ~loc:signature.loc
                "constructor delegation cycle in class '%s': %s" owner chain
            else visit path target);
        Hashtbl.replace states arity `Done
  in
  List.iter
    (fun (arity, _, _) -> visit [] arity)
    (Symtab.Class_scope.get_constructors scope)

let resolve_class st (c : Ast.class_decl) =
  let owner = c.class_name in
  let cs = class_scope st ~loc:c.class_loc owner in
  let cs =
    List.fold_left
      (fun cs (ctor : Ast.constructor_decl) ->
        let arity = List.length ctor.ctor_formals in
        let scope =
          Option.get (Symtab.Class_scope.get_constructor_scope cs ~arity)
        in
        let cs =
          match ctor.ctor_delegate with
          | None -> cs
          | Some args ->
              let target = List.length args in
              if
                Option.is_none
                  (Symtab.Class_scope.get_constructor_sig cs ~arity:target)
              then
                Diag.errorf ~code:Error_code.E_DELEGATION_ARITY_MISMATCH
                  ~loc:ctor.ctor_loc
                  "class '%s' has no delegation target of arity %d" owner target;
              List.iter (resolve_expr st ~owner ~scope) args;
              Symtab.Class_scope.set_delegation cs ~arity ~target
        in
        List.iter (resolve_stmt st ~owner ~scope) ctor.ctor_stmts;
        cs)
      cs (explicit_constructors c)
  in
  check_delegation_cycles owner cs;
  List.iter
    (fun (m : Ast.method_decl) ->
      let scope =
        Option.get (Symtab.Class_scope.get_method_scope cs ~name:m.mname)
      in
      Nonempty.iter (resolve_stmt st ~owner ~scope) m.body.stmts)
    c.methods;
  Symtab.add_class st ~name:owner ~loc:c.class_loc cs

let resolve_classes classes =
  let st = List.fold_left collect_class (Symtab.for_classes ()) classes in
  let st = List.fold_left collect_scopes st classes in
  List.fold_left resolve_class st classes

(* Compatibility for the -lo2 CLI option only. These top-level functions have
   no receiver, so this is invalid here. Remove this module when LO-2 retires. *)
module Legacy_lo2 = struct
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

  (* Slots are numbered across formals and hoisted locals as one frame. *)
  let scope_of_body (m : Ast.method_decl) : Symtab.scope =
    let bind kind (sc, slot) (name, ty, loc) =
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

  let rec resolve_expr (st : Symtab.t) (sc : Symtab.scope) (e : Ast.expr) : unit
      =
    match e.desc with
    | Lit _ -> ()
    | Var x -> resolve_var sc ~loc:e.eloc x
    | Call (f, args) ->
        if Option.is_none (Symtab.lookup_func st f) then
          Diag.errorf ~code:Error_code.E_UNKNOWN_METHOD ~loc:e.eloc
            "method '%s' is not declared" f;
        List.iter (resolve_expr st sc) args
    | This ->
        Diag.errorf ~code:Error_code.E_THIS_OUTSIDE_INSTANCE ~loc:e.eloc
          "this requires an enclosing class instance"
    | Null | New _ | MethodCall _ ->
        Diag.errorf ~code:Error_code.E_NAME_RESOLUTION_OTHER ~loc:e.eloc
          "object expressions are not supported in LO-2"
    | Unary (_, e) -> resolve_expr st sc e
    | Binary (_, l, r) ->
        resolve_expr st sc l;
        resolve_expr st sc r
    | Cond (c, a, b) ->
        resolve_expr st sc c;
        resolve_expr st sc a;
        resolve_expr st sc b

  let rec resolve_stmt (st : Symtab.t) (sc : Symtab.scope) (s : Ast.stmt) : unit
      =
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
    | CallStmt _ ->
        Diag.errorf ~code:Error_code.E_NAME_RESOLUTION_OTHER ~loc:s.sloc
          "receiver call statements are not supported in LO-2"
    | Break | Skip -> ()

  (* Declarations were hoisted into [sc] already; only the statements remain. *)
  and resolve_block (st : Symtab.t) (sc : Symtab.scope) (b : Ast.block) : unit =
    Nonempty.iter (resolve_stmt st sc) b.stmts

  let run (methods : Ast.method_decl list) : Symtab.t =
    let st = collect_funcs methods in
    let st =
      List.fold_left
        (fun st (m : Ast.method_decl) ->
          let sc = scope_of_body m in
          resolve_block st sc m.body;
          Symtab.add_body st (Symtab.key_of_method m) sc)
        st methods
    in
    st
end

(* LO-3 is the default; only the explicit LO-2 program shape uses compatibility. *)
let run program =
  let st =
    match program with
    | Ast.ClassProgram classes -> resolve_classes classes
    | Program methods -> Legacy_lo2.run methods
  in
  (program, st)

let pass : (Ast.t, Ast.t * Symtab.t) Pass.t =
  Pass.make ~name:"resolve" ~sentinel:Error_code.E_NAME_RESOLUTION_OTHER
    ~pp:(fun ppf (_, st) -> Symtab.dump ppf st)
    ~pp_in:Ast_printer.dump run
