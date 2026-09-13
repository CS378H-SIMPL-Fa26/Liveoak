open Liveoak_support
open Liveoak_frontend
open Ast
open Typed_ast

let string_of_ty = Ast_printer.string_of_ty

let internal ~loc message =
  Diag.errorf ~code:Error_code.E_TYPE_CHECK_OTHER ~loc "internal error: %s"
    message

let require ~loc message = function
  | Some value -> value
  | None -> internal ~loc message

type context = {
  symbols : Symtab.t;
  owner : string;
  scope : Symtab.Method_scope.t;
  return_ty : Ast.ty option; (* None for constructors. *)
}

let mismatch ?(code = Error_code.E_TYPE_MISMATCH) ~loc ~context ~expected
    ~actual =
  Diag.errorf ~code ~loc "%s has type %s; expected %s" context
    (string_of_ty actual) (string_of_ty expected)

(* Assignment compatibility: identical types, or a class below the expected
   one. *)
let compatible ctx ~(expected : Ast.ty) ~(actual : Ast.ty) : bool =
  match (expected, actual) with
  | TClass super, TClass sub -> Symtab.subtype ctx.symbols ~sub ~super
  | _ -> actual = expected

let expect ctx ?code ~loc ~context expected actual =
  if not (compatible ctx ~expected ~actual) then
    mismatch ?code ~loc ~context ~expected ~actual

let related ctx a b =
  Symtab.subtype ctx.symbols ~sub:a ~super:b
  || Symtab.subtype ctx.symbols ~sub:b ~super:a

(* Operand types select the monomorphic operator and its result type. *)
let resolve_binary ctx ~(loc : Loc.t) (op : Ast.binop) (left : Ast.ty)
    (right : Ast.ty) : Expr.binop * Ast.ty =
  match (op, left, right) with
  | Add, TInt, TInt -> (Iadd, TInt)
  | Sub, TInt, TInt -> (Isub, TInt)
  | Mul, TInt, TInt -> (Imul, TInt)
  | Div, TInt, TInt -> (Idiv, TInt)
  | Mod, TInt, TInt -> (Imod, TInt)
  | Lt, TInt, TInt -> (Ilt, TBool)
  | Gt, TInt, TInt -> (Igt, TBool)
  | Eq, TInt, TInt -> (Ieq, TBool)
  | Add, TString, TString -> (Sconcat, TString)
  | Mul, TString, TInt -> (Srepeat, TString)
  | Lt, TString, TString -> (Slt, TBool)
  | Gt, TString, TString -> (Sgt, TBool)
  | Eq, TString, TString -> (Seq, TBool)
  | Eq, TClass a, TClass b when related ctx a b -> (Req, TBool)
  | And, TBool, TBool -> (And, TBool)
  | Or, TBool, TBool -> (Or, TBool)
  | _ ->
      Diag.errorf ~code:Error_code.E_BINOP_TYPE_MISMATCH ~loc
        "operator '%s' cannot be applied to %s and %s"
        (Ast_printer.string_of_binop op)
        (string_of_ty left) (string_of_ty right)

let resolve_unary ~(loc : Loc.t) (op : Ast.unop) (operand : Ast.ty) :
    Expr.unop * Ast.ty =
  match (op, operand) with
  | Neg, TInt -> (Ineg, TInt)
  | Neg, TString -> (Srev, TString)
  | Not, TBool -> (Not, TBool)
  | Neg, actual ->
      Diag.errorf ~code:Error_code.E_UNOP_TYPE_MISMATCH ~loc
        "operator '~' cannot be applied to %s" (string_of_ty actual)
  | Not, actual ->
      mismatch ~code:Error_code.E_UNOP_TYPE_MISMATCH ~loc
        ~context:"operand of '!'" ~expected:TBool ~actual

let class_scope ctx ~loc owner =
  Symtab.get_class ctx.symbols ~name:owner
  |> require ~loc ("unresolved class '" ^ owner ^ "' reached typechecking")

let var_of_binding name (b : Symtab.Binding.t) : Var.t =
  { name; slot = b.slot; ty = b.ty; loc = b.loc }

let field_of_binding owner name (f : Symtab.Field.t) : Field.t =
  { owner; name; index = f.index; ty = f.ty; loc = f.loc }

let global_of_symtab : Symtab.Global.t -> Binding.global = function
  | In -> In
  | Out -> Out
  | Err -> Err

let lookup_binding ctx ~loc name : Binding.t =
  match
    Symtab.lookup_instance ctx.symbols ~owner:ctx.owner ~scope:ctx.scope ~name
    |> require ~loc ("unresolved variable '" ^ name ^ "' reached typechecking")
  with
  | Frame b -> Local (var_of_binding name b)
  | Field (owner, f) -> Field (field_of_binding owner name f)
  | Global g -> Global (global_of_symtab g)

(* Resolution already rejects stores to the pre-bound names. *)
let target_of_binding ~loc name : Binding.t -> Target.t = function
  | Local v -> Local v
  | Field f -> Field f
  | Global _ ->
      internal ~loc
        ("assignment to pre-bound name '" ^ name ^ "' reached typechecking")

let target_ty : Target.t -> Ast.ty = function
  | Local v -> v.ty
  | Field f -> f.ty

let binding_ty : Binding.t -> Ast.ty = function
  | Local v -> v.ty
  | Field f -> f.ty
  | Global In -> TClass "Input"
  | Global (Out | Err) -> TClass "Output"

let method_ref name (sg : Symtab.Method_sig.t) : Method_ref.t =
  { owner = sg.owner; name; params = sg.formals; ret = sg.ret }

let constructor_ref ctx ~loc owner arity : Constructor_ref.t =
  let sg =
    Symtab.Class_scope.get_constructor_sig (class_scope ctx ~loc owner) ~arity
    |> require ~loc
         ("unresolved constructor of '" ^ owner ^ "' reached typechecking")
  in
  { owner; params = sg.formals }

let expr ~loc ty desc : Expr.t = { desc; ty; loc }

(* A null-only expression has no inherent class type. Keep its checked
   structure private until an enclosing context supplies the class name. *)
type inferred = Known of Expr.t | Needs_class of (string -> Expr.t)

let inferred_name = function
  | Known e -> string_of_ty e.ty
  | Needs_class _ -> "null"

let materialize ctx ~code ~loc ~context expected = function
  | Known e ->
      expect ctx ~code ~loc ~context expected e.ty;
      e
  | Needs_class build -> (
      match expected with
      | Ast.TClass name -> build name
      | _ ->
          Diag.errorf ~code ~loc "%s is null; expected %s" context
            (string_of_ty expected))

let rec infer_expr ctx (source : Ast.expr) : inferred =
  let loc = source.eloc in
  let known ty desc = Known (expr ~loc ty desc) in
  match source.desc with
  | Lit (LInt _ as l) -> known TInt (Lit l)
  | Lit (LBool _ as l) -> known TBool (Lit l)
  | Lit (LString _ as l) -> known TString (Lit l)
  | Var name ->
      let b = lookup_binding ctx ~loc name in
      known (binding_ty b) (Var b)
  | This -> known (TClass ctx.owner) This
  | Null -> Needs_class (fun name -> expr ~loc (TClass name) Null)
  | New (owner, args) ->
      let target = constructor_ref ctx ~loc owner (List.length args) in
      let actuals =
        check_actuals ctx ~loc
          ~context:("constructor '" ^ owner ^ "'")
          target.params args
      in
      known (TClass owner) (New (target, actuals))
  | MethodCall (receiver, name, args) ->
      let call = check_call ctx ~loc ~as_statement:false receiver name args in
      known call.target.ret (MethodCall call)
  | SuperCall (name, args) ->
      let call = check_super_call ctx ~loc ~as_statement:false name args in
      known call.target.ret (MethodCall call)
  | Unary (op, operand) -> (
      match infer_expr ctx operand with
      | Known e ->
          let op, ty = resolve_unary ~loc op e.ty in
          known ty (Unary (op, e))
      | Needs_class _ ->
          Diag.errorf ~code:Error_code.E_UNOP_TYPE_MISMATCH ~loc
            "operator '%s' cannot be applied to null"
            (Ast_printer.string_of_unop op))
  | Binary (op, left, right) -> (
      let left = infer_expr ctx left in
      let right = infer_expr ctx right in
      let operands =
        match (op, left, right) with
        | _, Known l, Known r -> Some (l, r)
        | Eq, Known ({ ty = TClass name; _ } as l), Needs_class build ->
            Some (l, build name)
        | Eq, Needs_class build, Known ({ ty = TClass name; _ } as r) ->
            Some (build name, r)
        | _ -> None
      in
      match operands with
      | Some (l, r) ->
          let op, ty = resolve_binary ctx ~loc op l.ty r.ty in
          known ty (Binary (op, l, r))
      | None ->
          Diag.errorf ~code:Error_code.E_BINOP_TYPE_MISMATCH ~loc
            "operator '%s' cannot be applied to %s and %s without a compatible \
             class context"
            (Ast_printer.string_of_binop op)
            (inferred_name left) (inferred_name right))
  | Cond (condition, yes, no) -> (
      let condition =
        check_expr ctx ~code:Error_code.E_TYPE_MISMATCH
          ~context:"conditional condition" TBool condition
      in
      let yes = infer_expr ctx yes in
      let no = infer_expr ctx no in
      let mismatch () =
        Diag.errorf ~code:Error_code.E_CONDITIONAL_TYPE_MISMATCH ~loc
          "conditional branches have incompatible types: %s and %s"
          (inferred_name yes) (inferred_name no)
      in
      match (yes, no) with
      | Known y, Known n ->
          let ty =
            match (y.ty, n.ty) with
            | a, b when a = b -> a
            | TClass a, TClass b -> (
                match Symtab.join ctx.symbols a b with
                | Some c -> TClass c
                | None -> mismatch ())
            | _ -> mismatch ()
          in
          known ty (Cond (condition, y, n))
      | Known ({ ty = TClass name; _ } as y), Needs_class build ->
          known y.ty (Cond (condition, y, build name))
      | Needs_class build, Known ({ ty = TClass name; _ } as n) ->
          known n.ty (Cond (condition, build name, n))
      | Needs_class y, Needs_class n ->
          Needs_class
            (fun name ->
              expr ~loc (TClass name) (Cond (condition, y name, n name)))
      | _ -> mismatch ())
  | Cast (target, operand) -> (
      let target =
        match target with
        | TClass name -> name
        | ty ->
            Diag.errorf ~code:Error_code.E_CAST_TARGET_NOT_CLASS ~loc
              "cast target %s is not a class type" (string_of_ty ty)
      in
      match infer_expr ctx operand with
      | Needs_class build -> known (TClass target) (Cast (Upcast, build target))
      | Known ({ ty = TClass source; _ } as e) ->
          if Symtab.subtype ctx.symbols ~sub:source ~super:target then
            known (TClass target) (Cast (Upcast, e))
          else if Symtab.subtype ctx.symbols ~sub:target ~super:source then
            known (TClass target) (Cast (Downcast, e))
          else
            Diag.errorf ~code:Error_code.E_CAST_UNRELATED_TYPES ~loc
              "cannot cast %s to %s: neither class extends the other" source
              target
      | Known e ->
          Diag.errorf ~code:Error_code.E_CAST_SOURCE_NOT_CLASS ~loc
            "cast operand has type %s; expected a class type"
            (string_of_ty e.ty))
  | InstanceOf (operand, name) -> (
      match infer_expr ctx operand with
      | Needs_class build -> known TBool (InstanceOf (build name, name))
      | Known ({ ty = TClass _; _ } as e) -> known TBool (InstanceOf (e, name))
      | Known e ->
          Diag.errorf ~code:Error_code.E_INSTANCEOF_SOURCE_NOT_CLASS ~loc
            "instanceof operand has type %s; expected a class type"
            (string_of_ty e.ty))

and check_expr ctx ~code ~context expected source =
  materialize ctx ~code ~loc:source.Ast.eloc ~context expected
    (infer_expr ctx source)

and check_actuals ctx ~loc ~context params args =
  let expected = List.length params and received = List.length args in
  if expected <> received then
    Diag.errorf ~code:Error_code.E_ARITY_MISMATCH ~loc
      "%s expects %d arguments but received %d" context expected received;
  List.mapi
    (fun i (ty, arg) ->
      check_expr ctx ~code:Error_code.E_ACTUAL_TYPE_MISMATCH
        ~context:(Printf.sprintf "argument %d of %s" (i + 1) context)
        ty arg)
    (List.combine params args)

and check_call ctx ~loc ~as_statement receiver name args : Expr.call =
  (match receiver.Ast.desc with
  | Null ->
      Diag.errorf ~code:Error_code.E_NULL_LITERAL_RECEIVER ~loc:receiver.eloc
        "a null literal cannot be a method receiver"
  | _ -> ());
  let receiver =
    match infer_expr ctx receiver with
    | Known ({ ty = TClass _; _ } as e) -> e
    | inferred ->
        Diag.errorf ~code:Error_code.E_RECEIVER_NOT_CLASS_TYPE
          ~loc:receiver.eloc "method receiver must have a class type, found %s"
          (inferred_name inferred)
  in
  let owner =
    match receiver.ty with TClass name -> name | _ -> assert false
  in
  let sg =
    match Symtab.lookup_method ctx.symbols ~owner ~name with
    | Some sg -> sg
    | None ->
        Diag.errorf ~code:Error_code.E_UNKNOWN_METHOD ~loc
          "class '%s' has no method '%s'" owner name
  in
  check_call_target ctx ~loc ~as_statement ~dispatch:Expr.Virtual receiver sg
    name args

(* super.m(...): the receiver is [this]; the target is the nearest declaration
   of m above the enclosing class, which the inheritance check guarantees. *)
and check_super_call ctx ~loc ~as_statement name args : Expr.call =
  let parent =
    Symtab.Class_scope.get_parent (class_scope ctx ~loc ctx.owner)
    |> require ~loc "super call in a class without a parent"
  in
  let sg =
    Symtab.lookup_method ctx.symbols ~owner:parent ~name
    |> require ~loc ("unresolved super call to '" ^ name ^ "'")
  in
  let receiver = expr ~loc (TClass ctx.owner) This in
  check_call_target ctx ~loc ~as_statement ~dispatch:Expr.Direct receiver sg
    name args

and check_call_target ctx ~loc ~as_statement ~dispatch receiver
    (sg : Symtab.Method_sig.t) name args : Expr.call =
  let owner = sg.owner in
  if as_statement && sg.ret <> TVoid then
    Diag.errorf ~code:Error_code.E_NONVOID_CALL_AS_STATEMENT ~loc
      "non-void method '%s.%s' cannot be used as a statement" owner name;
  if (not as_statement) && sg.ret = TVoid then
    Diag.errorf ~code:Error_code.E_VOID_CALL_IN_EXPRESSION ~loc
      "void method '%s.%s' cannot be used as a value" owner name;
  let actuals =
    check_actuals ctx ~loc
      ~context:("method '" ^ owner ^ "." ^ name ^ "'")
      sg.formals args
  in
  { receiver; target = method_ref name sg; actuals; dispatch }

let check_assignment ctx (target : Target.t) value : Stmt.kind =
  let value =
    check_expr ctx ~code:Error_code.E_ASSIGN_TYPE_MISMATCH
      ~context:"assignment value" (target_ty target) value
  in
  Assign (target, value)

let rec check_stmt ctx (s : Ast.stmt) : Stmt.t =
  let loc = s.sloc in
  let desc : Stmt.kind =
    match s.desc with
    | Assign (name, value) ->
        let target =
          target_of_binding ~loc name (lookup_binding ctx ~loc name)
        in
        check_assignment ctx target value
    | CallStmt (receiver, name, args) ->
        CallStmt (check_call ctx ~loc ~as_statement:true receiver name args)
    | SuperCallStmt (name, args) ->
        CallStmt (check_super_call ctx ~loc ~as_statement:true name args)
    | If (condition, yes, no) ->
        let condition =
          check_expr ctx ~code:Error_code.E_TYPE_MISMATCH
            ~context:"if condition" TBool condition
        in
        If (condition, check_block ctx yes, check_block ctx no)
    | While (condition, body) ->
        let condition =
          check_expr ctx ~code:Error_code.E_TYPE_MISMATCH
            ~context:"while condition" TBool condition
        in
        While (condition, check_block ctx body)
    | Return value ->
        let ty =
          match ctx.return_ty with
          | Some ty when ty <> TVoid -> ty
          | _ -> internal ~loc "forbidden return reached typechecking"
        in
        Return
          (check_expr ctx ~code:Error_code.E_RETURN_TYPE_MISMATCH
             ~context:"return expression" ty value)
    | Break -> Break
    | Skip -> Skip
  in
  { desc; loc }

and check_block ctx (b : Ast.block) = Nonempty.map (check_stmt ctx) b.stmts

let frame_vars scope =
  let formals, locals =
    List.partition
      (fun (_, (b : Symtab.Binding.t)) -> b.kind = Formal)
      (Symtab.Method_scope.get_all scope)
  in
  let vars = List.map (fun (name, b) -> var_of_binding name b) in
  (vars formals, vars locals)

let check_method symbols owner class_scope (m : Ast.method_decl) : Method.t =
  let sg =
    Symtab.Class_scope.get_method_sig class_scope ~name:m.mname
    |> require ~loc:m.mloc "missing method signature"
  in
  let scope =
    Symtab.Class_scope.get_method_scope class_scope ~name:m.mname
    |> require ~loc:m.mloc "missing method scope"
  in
  let ctx = { symbols; owner; scope; return_ty = Some sg.ret } in
  let formals, locals = frame_vars scope in
  {
    target = method_ref m.mname sg;
    formals;
    locals;
    body = Source (check_block ctx m.body);
    loc = m.mloc;
  }

let check_constructor symbols owner class_scope (c : Ast.constructor_decl) :
    Constructor.t =
  let arity = List.length c.ctor_formals in
  let scope =
    Symtab.Class_scope.get_constructor_scope class_scope ~arity
    |> require ~loc:c.ctor_loc "missing constructor scope"
  in
  let ctx = { symbols; owner; scope; return_ty = None } in
  let target = constructor_ref ctx ~loc:c.ctor_loc owner arity in
  let formals, locals = frame_vars scope in
  let delegate =
    Option.map
      (fun (Ast.This args | Super args) ->
        let target =
          match
            Symtab.Class_scope.get_delegation class_scope ~arity
            |> require ~loc:c.ctor_loc "missing resolved delegation target"
          with
          | Sibling arity -> constructor_ref ctx ~loc:c.ctor_loc owner arity
          | Parent arity ->
              let parent =
                Symtab.Class_scope.get_parent class_scope
                |> require ~loc:c.ctor_loc "super delegation without a parent"
              in
              constructor_ref ctx ~loc:c.ctor_loc parent arity
        in
        let actuals =
          check_actuals ctx ~loc:c.ctor_loc
            ~context:("delegation in '" ^ owner ^ "'")
            target.params args
        in
        { Constructor.target; actuals; loc = c.ctor_loc })
      c.ctor_delegate
  in
  {
    target;
    formals;
    locals;
    delegate;
    body = List.map (check_stmt ctx) c.ctor_stmts;
    loc = c.ctor_loc;
  }

let synthesize_constructor symbols owner loc (fields : Field.t list) :
    Constructor.t =
  let scope =
    List.fold_left
      (fun scope (field : Field.t) ->
        Symtab.Method_scope.add_binding scope ~var_name:field.name
          (Symtab.Binding.create ~kind:Formal ~slot:field.index ~ty:field.ty
             ~loc:field.loc))
      Symtab.Method_scope.empty fields
  in
  let ctx = { symbols; owner; scope; return_ty = None } in
  let target = constructor_ref ctx ~loc owner (List.length fields) in
  if target.params <> List.map (fun (f : Field.t) -> f.ty) fields then
    internal ~loc "implicit constructor signature disagrees with fields";
  let formals, locals = frame_vars scope in
  let body =
    List.map
      (fun (field : Field.t) ->
        let value : Ast.expr = { desc = Var field.name; eloc = field.loc } in
        {
          Stmt.desc = check_assignment ctx (Field field) value;
          loc = field.loc;
        })
      fields
  in
  { target; formals; locals; delegate = None; body; loc }

let intrinsic ~loc owner name : Method.intrinsic =
  match (owner, name) with
  | "Input", "read_int" -> Read_int
  | "Input", "read_bool" -> Read_bool
  | "Input", "read_string" -> Read_string
  | "Input", "eof" -> Eof
  | "Output", "print_int" -> Print_int
  | "Output", "print_bool" -> Print_bool
  | "Output", "print_string" -> Print_string
  | "Output", "println" -> Println
  | _ -> internal ~loc "unknown preamble method"

let check_preamble owner loc scope : Class.t =
  let methods =
    List.map
      (fun (name, (sg : Symtab.Method_sig.t), _) ->
        let formals =
          List.mapi
            (fun slot ty ->
              {
                Var.name = "arg" ^ string_of_int slot;
                slot;
                ty;
                loc = Loc.dummy;
              })
            sg.formals
        in
        {
          Method.target = method_ref name sg;
          formals;
          locals = [];
          body = Intrinsic (intrinsic ~loc owner name);
          loc;
        })
      (Symtab.Class_scope.get_methods scope)
  in
  { name = owner; parent = None; fields = []; constructors = []; methods; loc }

let run (Ast.ClassProgram classes, symbols) : Typed_ast.t =
  let typed =
    List.map
      (fun (owner, loc, scope) ->
        if owner = "Input" || owner = "Output" then
          check_preamble owner loc scope
        else
          let source =
            List.find_opt
              (fun (c : Ast.class_decl) -> c.class_name = owner)
              classes
            |> require ~loc "symbol table class has no source declaration"
          in
          let fields =
            List.map
              (fun (name, f) -> field_of_binding owner name f)
              (Symtab.Class_scope.get_fields scope)
          in
          let constructors =
            match source.constructors with
            | None -> [ synthesize_constructor symbols owner loc fields ]
            | Some ctors ->
                List.map
                  (check_constructor symbols owner scope)
                  (Nonempty.to_list ctors)
          in
          let methods =
            List.map (check_method symbols owner scope) source.methods
          in
          {
            Class.name = owner;
            parent = Symtab.Class_scope.get_parent scope;
            fields;
            constructors;
            methods;
            loc;
          })
      (Symtab.get_classes symbols)
  in
  Program typed

let pass : (Ast.t * Symtab.t, Typed_ast.t) Pass.t =
  Pass.make ~name:"typecheck" ~sentinel:Error_code.E_TYPE_CHECK_OTHER
    ~pp:Typed_ast.dump
    ~pp_in:(fun ppf (ast, _) -> Ast_printer.dump ppf ast)
    run
