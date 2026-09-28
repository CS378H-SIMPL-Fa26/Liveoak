open Liveoak_support
open Liveoak_frontend
module SMap = Map.Make (String)

(* Every check here reads declarations only; bodies are visited just to find
   the super.m(...) forms, whose target is a declaration-level question. *)

let rec iter_expr (f : Ast.expr -> unit) (e : Ast.expr) : unit =
  f e;
  let recur = iter_expr f in
  match e.desc with
  | Lit _ | Var _ | This | Null -> ()
  | New (_, args) | SuperCall (_, args) -> List.iter recur args
  | MethodCall (receiver, _, args) ->
      recur receiver;
      List.iter recur args
  | Unary (_, e) | Cast (_, e) | InstanceOf (e, _) -> recur e
  | Binary (_, l, r) ->
      recur l;
      recur r
  | Cond (c, a, b) ->
      recur c;
      recur a;
      recur b

let rec iter_stmt ~(expr : Ast.expr -> unit) ~(stmt : Ast.stmt -> unit)
    (s : Ast.stmt) : unit =
  stmt s;
  let block (b : Ast.block) = Nonempty.iter (iter_stmt ~expr ~stmt) b.stmts in
  match s.desc with
  | Assign (_, e) | Return e -> expr e
  | CallStmt (receiver, _, args) ->
      expr receiver;
      List.iter expr args
  | SuperCallStmt (_, args) -> List.iter expr args
  | If (c, yes, no) ->
      expr c;
      block yes;
      block no
  | While (c, body) ->
      expr c;
      block body
  | Break | Skip -> ()

(* Every super.m(...) of a class body, as (m, loc), in source order. *)
let super_calls (c : Ast.class_decl) : (string * Loc.t) list =
  let found = ref [] in
  let expr (e : Ast.expr) =
    match e.desc with
    | SuperCall (name, _) -> found := (name, e.eloc) :: !found
    | _ -> ()
  in
  let stmt (s : Ast.stmt) =
    match s.desc with
    | SuperCallStmt (name, _) -> found := (name, s.sloc) :: !found
    | _ -> ()
  in
  let visit_stmt = iter_stmt ~expr:(iter_expr expr) ~stmt in
  List.iter
    (fun (m : Ast.method_decl) -> Nonempty.iter visit_stmt m.body.stmts)
    c.methods;
  Option.iter
    (Nonempty.iter (fun (ctor : Ast.constructor_decl) ->
         Option.iter
           (fun (Ast.This args | Super args) -> List.iter (iter_expr expr) args)
           ctor.ctor_delegate;
         List.iter visit_stmt ctor.ctor_stmts))
    c.constructors;
  List.rev !found

let check_parent (classes : Ast.class_decl SMap.t) (c : Ast.class_decl) : unit =
  let loc = c.class_loc in
  Option.iter
    (fun parent ->
      if c.class_name = "Main" then
        Diag.errorf ~code:Error_code.E_MAIN_CLASS_EXTENDS ~loc
          "the entry-point class 'Main' cannot extend '%s'" parent;
      if parent = "Main" then
        Diag.errorf ~code:Error_code.E_ENTRY_POINT_OTHER ~loc
          "class '%s' cannot extend the entry-point class 'Main'" c.class_name;
      if parent = "Input" || parent = "Output" then
        Diag.errorf ~code:Error_code.E_INHERITANCE_CHECK_OTHER ~loc
          "class '%s' cannot extend the preamble class '%s'" c.class_name parent;
      if not (SMap.mem parent classes) then
        Diag.errorf ~code:Error_code.E_UNKNOWN_CLASS ~loc
          "class '%s' extends undeclared class '%s'" c.class_name parent)
    c.parent

(* Report a cycle at the first of its classes in source order. A walk that
   meets a class other than its start has wandered onto a cycle reported
   elsewhere, so it just stops. *)
let check_cycle (classes : Ast.class_decl SMap.t) (c : Ast.class_decl) : unit =
  let rec walk path name =
    match (SMap.find name classes).parent with
    | None -> ()
    | Some parent when parent = c.class_name ->
        Diag.errorf ~code:Error_code.E_INHERITANCE_CYCLE ~loc:c.class_loc
          "inheritance cycle: %s"
          (String.concat " -> " (List.rev (parent :: path)))
    | Some parent ->
        if not (List.mem parent path) then walk (parent :: path) parent
  in
  walk [ c.class_name ] c.class_name

(* Nearest first. Only meaningful once cycles are excluded. *)
let ancestors (classes : Ast.class_decl SMap.t) (c : Ast.class_decl) :
    Ast.class_decl list =
  let rec walk (c : Ast.class_decl) =
    match c.parent with
    | None -> []
    | Some parent ->
        let p = SMap.find parent classes in
        p :: walk p
  in
  walk c

let field_names (c : Ast.class_decl) : (string * Loc.t) list =
  List.concat_map (fun (d : Ast.var_decl) -> Nonempty.to_list d.names) c.fields

let check_fields (ancestors : Ast.class_decl list) (c : Ast.class_decl) : unit =
  List.iter
    (fun (name, loc) ->
      List.iter
        (fun (a : Ast.class_decl) ->
          if List.mem_assoc name (field_names a) then
            Diag.errorf ~code:Error_code.E_FIELD_SHADOWING ~loc
              "field '%s' of class '%s' shadows the field declared by class \
               '%s'"
              name c.class_name a.class_name)
        ancestors)
    (field_names c)

let find_method (name : string) (classes : Ast.class_decl list) :
    (Ast.class_decl * Ast.method_decl) option =
  List.find_map
    (fun (c : Ast.class_decl) ->
      Option.map
        (fun m -> (c, m))
        (List.find_opt (fun (m : Ast.method_decl) -> m.mname = name) c.methods))
    classes

let check_overrides (ancestors : Ast.class_decl list) (c : Ast.class_decl) :
    unit =
  let same_signature (a : Ast.method_decl) (b : Ast.method_decl) =
    List.equal
      (fun (x : Ast.formal) (y : Ast.formal) -> Ty.equal x.fty y.fty)
      a.formals b.formals
    && Ty.equal a.ret b.ret
  in
  List.iter
    (fun (m : Ast.method_decl) ->
      match find_method m.mname ancestors with
      | Some (a, overridden) when not (same_signature overridden m) ->
          Diag.errorf ~code:Error_code.E_OVERRIDE_SIGNATURE_MISMATCH ~loc:m.mloc
            "method '%s.%s' overrides '%s.%s' with a different signature"
            c.class_name m.mname a.class_name m.mname
      | _ -> ())
    c.methods

let check_constructors (c : Ast.class_decl) : unit =
  match (c.parent, c.constructors) with
  | Some parent, None ->
      Diag.errorf ~code:Error_code.E_MISSING_CONSTRUCTOR_IN_INHERITING_CLASS
        ~loc:c.class_loc
        "class '%s' extends '%s' but declares no constructor section"
        c.class_name parent
  | Some _, Some ctors ->
      Nonempty.iter
        (fun (ctor : Ast.constructor_decl) ->
          match ctor.ctor_delegate with
          | Some _ -> ()
          | None ->
              Diag.errorf ~code:Error_code.E_INHERITANCE_CHECK_OTHER
                ~loc:ctor.ctor_loc
                "constructor '%s' of inheriting class '%s' must begin with \
                 super(...) or this(...)"
                ctor.ctor_name c.class_name)
        ctors
  | None, Some ctors ->
      Nonempty.iter
        (fun (ctor : Ast.constructor_decl) ->
          match ctor.ctor_delegate with
          | Some (Super _) ->
              Diag.errorf ~code:Error_code.E_SUPER_IN_ROOT_CLASS
                ~loc:ctor.ctor_loc
                "constructor '%s' delegates to super(...) but class '%s' has \
                 no parent"
                ctor.ctor_name c.class_name
          | Some (This _) | None -> ())
        ctors
  | None, None -> ()

let check_super_calls (ancestors : Ast.class_decl list) (c : Ast.class_decl) :
    unit =
  List.iter
    (fun (name, loc) ->
      match c.parent with
      | None ->
          Diag.errorf ~code:Error_code.E_SUPER_METHOD_IN_ROOT_CLASS ~loc
            "super.%s(...) in class '%s', which has no parent" name c.class_name
      | Some _ ->
          if Option.is_none (find_method name ancestors) then
            Diag.errorf ~code:Error_code.E_SUPER_METHOD_UNRESOLVED ~loc
              "super.%s(...) in class '%s': no ancestor declares method '%s'"
              name c.class_name name)
    (super_calls c)

let check_classes (classes : Ast.class_decl list) : unit =
  let table =
    List.fold_left
      (fun table (c : Ast.class_decl) -> SMap.add c.class_name c table)
      SMap.empty classes
  in
  List.iter (check_parent table) classes;
  List.iter (check_cycle table) classes;
  List.iter
    (fun (c : Ast.class_decl) ->
      let ancestors = ancestors table c in
      check_fields ancestors c;
      check_overrides ancestors c;
      check_constructors c;
      check_super_calls ancestors c)
    classes

let run (Ast.ClassProgram classes as program : Ast.t) : Ast.t =
  check_classes classes;
  program

let pass : (Ast.t, Ast.t) Pass.t =
  Pass.make ~name:"inherit" ~sentinel:Error_code.E_INHERITANCE_CHECK_OTHER
    ~pp:Ast_printer.dump ~pp_in:Ast_printer.dump run
