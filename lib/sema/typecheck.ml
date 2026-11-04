open Liveoak_support
open Liveoak_frontend
open Typed_ast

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
  return_ty : Ty.t option; (* None for constructors. *)
}

let mismatch ?(code = Error_code.E_TYPE_MISMATCH) ~loc ~context ~expected
    ~actual =
  Diag.errorf ~code ~loc "%s has type %s; expected %s" context
    (Ty.to_string actual) (Ty.to_string expected)

(* Assignment compatibility includes class subtyping, generator variance,
   and null for either reference type. *)
let rec compatible ctx ~(expected : Ty.t) ~(actual : Ty.t) : bool =
  match (expected, actual) with
  | Ty.Class super, Ty.Class sub -> Symtab.subtype ctx.symbols ~sub ~super
  | (Ty.Class _ | Ty.Gen _), Ty.Null -> true
  | Ty.Gen expected, Ty.Gen actual -> (
      compatible ctx ~expected:expected.output ~actual:actual.output
      &&
      match (expected.input, actual.input) with
      | None, None -> true
      | Some expected, Some actual ->
          compatible ctx ~expected:actual ~actual:expected
      | _ -> false)
  | _ -> Ty.equal actual expected

(* Outputs join covariantly; inputs meet contravariantly. *)
let rec join ctx a b =
  if compatible ctx ~expected:a ~actual:b then Some a
  else if compatible ctx ~expected:b ~actual:a then Some b
  else
    match (a, b) with
    | Ty.Class a, Ty.Class b ->
        Option.map (fun c -> Ty.Class c) (Symtab.join ctx.symbols a b)
    | Ty.Gen a, Ty.Gen b -> (
        match (join ctx a.output b.output, a.input, b.input) with
        | Some output, None, None -> Some (Ty.Gen { input = None; output })
        | Some output, Some a, Some b ->
            Option.map
              (fun input -> Ty.Gen { input = Some input; output })
              (meet ctx a b)
        | _ -> None)
    | _ -> None

and meet ctx a b =
  (* The FSD only defines an input meet for related types. Compatibility
     already compares nested generator types recursively. *)
  if compatible ctx ~expected:a ~actual:b then Some b
  else if compatible ctx ~expected:b ~actual:a then Some a
  else None

let expect ctx ?code ~loc ~context expected actual =
  if not (compatible ctx ~expected ~actual) then
    mismatch ?code ~loc ~context ~expected ~actual

let related ctx a b =
  Symtab.subtype ctx.symbols ~sub:a ~super:b
  || Symtab.subtype ctx.symbols ~sub:b ~super:a

(* Operand types select the monomorphic operator and its result type. *)
let resolve_binary ctx ~(loc : Loc.t) (op : Ast.Expr.binop) (left : Ty.t)
    (right : Ty.t) : Expr.binop * Ty.t =
  match (op, left, right) with
  | Add, Ty.Int, Ty.Int -> (Iadd, Ty.Int)
  | Sub, Ty.Int, Ty.Int -> (Isub, Ty.Int)
  | Mul, Ty.Int, Ty.Int -> (Imul, Ty.Int)
  | Div, Ty.Int, Ty.Int -> (Idiv, Ty.Int)
  | Mod, Ty.Int, Ty.Int -> (Imod, Ty.Int)
  | Lt, Ty.Int, Ty.Int -> (Ilt, Ty.Bool)
  | Gt, Ty.Int, Ty.Int -> (Igt, Ty.Bool)
  | Eq, Ty.Int, Ty.Int -> (Ieq, Ty.Bool)
  | Add, Ty.String, Ty.String -> (Sconcat, Ty.String)
  | Mul, Ty.String, Ty.Int -> (Srepeat, Ty.String)
  | Lt, Ty.String, Ty.String -> (Slt, Ty.Bool)
  | Gt, Ty.String, Ty.String -> (Sgt, Ty.Bool)
  | Eq, Ty.String, Ty.String -> (Seq, Ty.Bool)
  | And, Ty.Bool, Ty.Bool -> (And, Ty.Bool)
  | Or, Ty.Bool, Ty.Bool -> (Or, Ty.Bool)
  | Eq, Ty.Class a, Ty.Class b when related ctx a b -> (Req, Ty.Bool)
  | Eq, Ty.Gen _, Ty.Gen _
    when compatible ctx ~expected:left ~actual:right
         || compatible ctx ~expected:right ~actual:left ->
      (Req, Ty.Bool)
  | Eq, Ty.Gen _, Ty.Null | Eq, Ty.Null, Ty.Gen _ -> (Req, Ty.Bool)
  | Eq, Ty.Class _, Ty.Null | Eq, Ty.Null, Ty.Class _ | Eq, Ty.Null, Ty.Null ->
      (Req, Ty.Bool)
  | _ ->
      Diag.errorf ~code:Error_code.E_BINOP_TYPE_MISMATCH ~loc
        "operator '%s' cannot be applied to %s and %s"
        (Ast_printer.string_of_binop op)
        (Ty.to_string left) (Ty.to_string right)

let resolve_unary ~(loc : Loc.t) (op : Ast.Expr.unop) (operand : Ty.t) :
    Expr.unop * Ty.t =
  match (op, operand) with
  | Neg, Ty.Int -> (Ineg, Ty.Int)
  | Neg, Ty.String -> (Srev, Ty.String)
  | Not, Ty.Bool -> (Not, Ty.Bool)
  | Neg, actual ->
      Diag.errorf ~code:Error_code.E_UNOP_TYPE_MISMATCH ~loc
        "operator '~' cannot be applied to %s" (Ty.to_string actual)
  | Not, actual ->
      mismatch ~code:Error_code.E_UNOP_TYPE_MISMATCH ~loc
        ~context:"operand of '!'" ~expected:Ty.Bool ~actual

let class_scope ctx ~loc owner =
  Symtab.get_class ctx.symbols ~name:owner
  |> require ~loc ("unresolved class '" ^ owner ^ "' reached typechecking")

let var_of_binding name (b : Symtab.Binding.t) : Var.t =
  { name; slot = b.slot; ty = b.ty; loc = b.loc }

let field_of_binding owner name (f : Symtab.Field.t) : Field.t =
  { owner; name; index = f.index; ty = f.ty; loc = f.loc }

let lookup_binding ctx ~loc name : Binding.t =
  match
    Symtab.lookup_instance ctx.symbols ~owner:ctx.owner ~scope:ctx.scope ~name
    |> require ~loc ("unresolved variable '" ^ name ^ "' reached typechecking")
  with
  | Frame b -> Local (var_of_binding name b)
  | Field (owner, f) -> Field (field_of_binding owner name f)
  | Global g -> Global g

(* Resolution already rejects stores to the pre-bound names. *)
let target_of_binding ~loc name : Binding.t -> Target.t = function
  | Local v -> Local v
  | Field f -> Field f
  | Global _ ->
      internal ~loc
        ("assignment to pre-bound name '" ^ name ^ "' reached typechecking")

let target_ty : Target.t -> Ty.t = function Local v -> v.ty | Field f -> f.ty

let binding_ty : Binding.t -> Ty.t = function
  | Local v -> v.ty
  | Field f -> f.ty
  | Global g -> Global.ty g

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

(* g.next(), g.done() and g.send(a) resolve on the generator's type. *)
let generator_signature ~loc (generator : Expr.t) name =
  match (generator.ty, name) with
  | Ty.Gen { output; _ }, "next" -> ([], output)
  | Ty.Gen _, "done" -> ([], Ty.Bool)
  | Ty.Gen { input = Some input; output }, "send" -> ([ input ], output)
  | ty, _ ->
      Diag.errorf ~code:Error_code.E_UNKNOWN_METHOD ~loc
        "type '%s' has no method '%s'" (Ty.to_string ty) name

let rec infer_expr ctx (source : Ast.Expr.t) : Expr.t =
  let loc = source.loc in
  match source.desc with
  | Lit (LInt _ as l) -> expr ~loc Ty.Int (Lit l)
  | Lit (LBool _ as l) -> expr ~loc Ty.Bool (Lit l)
  | Lit (LString _ as l) -> expr ~loc Ty.String (Lit l)
  | Var name ->
      let b = lookup_binding ctx ~loc name in
      expr ~loc (binding_ty b) (Var b)
  | This -> expr ~loc (Ty.Class ctx.owner) This
  | Null -> expr ~loc Ty.Null Null
  | New (owner, args) ->
      let target = constructor_ref ctx ~loc owner (List.length args) in
      let actuals =
        check_actuals ctx ~loc
          ~context:("constructor '" ^ owner ^ "'")
          target.params args
      in
      expr ~loc (Ty.Class owner) (New (target, actuals))
  | MethodCall (receiver, name, args) -> (
      let receiver = infer_receiver ctx receiver in
      match receiver.ty with
      | Ty.Gen _ -> check_generator ctx ~loc receiver name args
      | _ ->
          let call =
            check_call ctx ~loc ~as_statement:false receiver name args
          in
          expr ~loc call.target.ret (MethodCall call))
  | SuperCall (name, args) ->
      let call = check_super_call ctx ~loc ~as_statement:false name args in
      expr ~loc call.target.ret (MethodCall call)
  | Unary (op, operand) ->
      let operand = infer_expr ctx operand in
      let op, ty = resolve_unary ~loc op operand.ty in
      expr ~loc ty (Unary (op, operand))
  | Binary (op, left, right) ->
      let left = infer_expr ctx left in
      let right = infer_expr ctx right in
      let op, ty = resolve_binary ctx ~loc op left.ty right.ty in
      expr ~loc ty (Binary (op, left, right))
  | Cond (condition, yes, no) ->
      let condition =
        check_expr ctx ~code:Error_code.E_TYPE_MISMATCH
          ~context:"conditional condition" Ty.Bool condition
      in
      let yes = infer_expr ctx yes in
      let no = infer_expr ctx no in
      let mismatch () =
        Diag.errorf ~code:Error_code.E_CONDITIONAL_TYPE_MISMATCH ~loc
          "conditional branches have incompatible types: %s and %s"
          (Ty.to_string yes.ty) (Ty.to_string no.ty)
      in
      let ty =
        match join ctx yes.ty no.ty with Some ty -> ty | None -> mismatch ()
      in
      expr ~loc ty (Cond (condition, yes, no))
  | Cast (target, operand) -> (
      let target =
        match target with
        | Ty.Class name -> name
        | ty ->
            Diag.errorf ~code:Error_code.E_CAST_TARGET_NOT_CLASS ~loc
              "cast target %s is not a class type" (Ty.to_string ty)
      in
      let operand = infer_expr ctx operand in
      match operand.ty with
      | Ty.Null -> expr ~loc (Ty.Class target) (Cast (Upcast, operand))
      | Ty.Class source ->
          if Symtab.subtype ctx.symbols ~sub:source ~super:target then
            expr ~loc (Ty.Class target) (Cast (Upcast, operand))
          else if Symtab.subtype ctx.symbols ~sub:target ~super:source then
            expr ~loc (Ty.Class target) (Cast (Downcast, operand))
          else
            Diag.errorf ~code:Error_code.E_CAST_UNRELATED_TYPES ~loc
              "cannot cast %s to %s: neither class extends the other" source
              target
      | ty ->
          Diag.errorf ~code:Error_code.E_CAST_SOURCE_NOT_CLASS ~loc
            "cast operand has type %s; expected a class type" (Ty.to_string ty))
  | InstanceOf (operand, name) -> (
      let operand = infer_expr ctx operand in
      match operand.ty with
      | Ty.Class _ | Ty.Null -> expr ~loc Ty.Bool (InstanceOf (operand, name))
      | ty ->
          Diag.errorf ~code:Error_code.E_INSTANCEOF_SOURCE_NOT_CLASS ~loc
            "instanceof operand has type %s; expected a class type"
            (Ty.to_string ty))

and check_expr ctx ~code ~context expected source =
  let e = infer_expr ctx source in
  expect ctx ~code ~loc:e.loc ~context expected e.ty;
  e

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

and infer_receiver ctx (receiver : Ast.Expr.t) : Expr.t =
  (match receiver.desc with
  | Null ->
      Diag.errorf ~code:Error_code.E_NULL_LITERAL_RECEIVER ~loc:receiver.loc
        "a null literal cannot be a method receiver"
  | _ -> ());
  infer_expr ctx receiver

and check_generator ctx ~loc (generator : Expr.t) name args : Expr.t =
  let params, ret = generator_signature ~loc generator name in
  let context = Printf.sprintf "'%s.%s'" (Ty.to_string generator.ty) name in
  let desc : Expr.kind =
    match (name, check_actuals ctx ~loc ~context params args) with
    | "next", [] -> Resume (generator, None)
    | "send", [ value ] -> Resume (generator, Some value)
    | "done", [] -> Is_done generator
    | _ -> internal ~loc "generator operation arity"
  in
  expr ~loc ret desc

and check_call ctx ~loc ~as_statement (receiver : Expr.t) name args : Expr.call
    =
  let sg =
    match receiver.ty with
    | Ty.Class owner -> (
        match Symtab.lookup_method ctx.symbols ~owner ~name with
        | Some sg -> sg
        | None ->
            Diag.errorf ~code:Error_code.E_UNKNOWN_METHOD ~loc
              "class '%s' has no method '%s'" owner name)
    | ty ->
        Diag.errorf ~code:Error_code.E_RECEIVER_NOT_CLASS_TYPE ~loc:receiver.loc
          "method receiver must have a class or generator type, found %s"
          (Ty.to_string ty)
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
  let receiver = expr ~loc (Ty.Class ctx.owner) This in
  check_call_target ctx ~loc ~as_statement ~dispatch:Expr.Direct receiver sg
    name args

and check_call_target ctx ~loc ~as_statement ~dispatch receiver
    (sg : Symtab.Method_sig.t) name args : Expr.call =
  let owner = sg.owner in
  if as_statement && not (Ty.equal sg.ret Void) then
    Diag.errorf ~code:Error_code.E_NONVOID_CALL_AS_STATEMENT ~loc
      "non-void method '%s.%s' cannot be used as a statement" owner name;
  if (not as_statement) && Ty.equal sg.ret Void then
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

let rec check_stmt ctx (s : Ast.Stmt.t) : Stmt.t =
  let loc = s.loc in
  let desc : Stmt.kind =
    match s.desc with
    | Assign (name, value) ->
        let target =
          target_of_binding ~loc name (lookup_binding ctx ~loc name)
        in
        check_assignment ctx target value
    | CallStmt (receiver, name, args) -> (
        let receiver = infer_receiver ctx receiver in
        match receiver.ty with
        | Ty.Gen _ ->
            (* Every generator operation returns a value. *)
            ignore (generator_signature ~loc receiver name);
            Diag.errorf ~code:Error_code.E_NONVOID_CALL_AS_STATEMENT ~loc
              "generator operation '%s.%s' cannot be used as a statement"
              (Ty.to_string receiver.ty) name
        | _ ->
            CallStmt (check_call ctx ~loc ~as_statement:true receiver name args)
        )
    | SuperCallStmt (name, args) ->
        CallStmt (check_super_call ctx ~loc ~as_statement:true name args)
    | If (condition, yes, no) ->
        let condition =
          check_expr ctx ~code:Error_code.E_TYPE_MISMATCH
            ~context:"if condition" Ty.Bool condition
        in
        If (condition, check_block ctx yes, check_block ctx no)
    | While (condition, body) ->
        let condition =
          check_expr ctx ~code:Error_code.E_TYPE_MISMATCH
            ~context:"while condition" Ty.Bool condition
        in
        While (condition, check_block ctx body)
    | Return value ->
        let ty =
          match ctx.return_ty with
          | Some ty when not (Ty.equal ty Void) -> ty
          | _ -> internal ~loc "forbidden return reached typechecking"
        in
        Return
          (check_expr ctx ~code:Error_code.E_RETURN_TYPE_MISMATCH
             ~context:"return expression" ty value)
    | Yield value | Receive (_, value) -> (
        let input, output =
          match ctx.return_ty with
          | Some (Ty.Gen { input; output }) -> (input, output)
          | _ ->
              Diag.errorf ~code:Error_code.E_YIELD_OUTSIDE_GENERATOR ~loc
                "yield is only allowed in a generator method"
        in
        let value =
          check_expr ctx ~code:Error_code.E_YIELD_TYPE_MISMATCH
            ~context:"yielded value" output value
        in
        match s.desc with
        | Yield _ -> Yield value
        | Receive (name, _) ->
            let input =
              match input with
              | Some ty -> ty
              | None ->
                  Diag.errorf ~code:Error_code.E_RECEIVE_WITHOUT_INPUT ~loc
                    "receiving a sent value requires gen (S) T"
            in
            let target =
              target_of_binding ~loc name (lookup_binding ctx ~loc name)
            in
            expect ctx ~code:Error_code.E_ASSIGN_TYPE_MISMATCH ~loc
              ~context:"received value" (target_ty target) input;
            Receive (target, value)
        | _ -> assert false)
    | Break -> Break
    | Skip -> Skip
  in
  { desc; loc }

and check_block ctx (b : Ast.Stmt.block) = Nonempty.map (check_stmt ctx) b.stmts

let frame_vars scope =
  let formals, locals =
    List.partition
      (fun (_, (b : Symtab.Binding.t)) -> b.kind = Formal)
      (Symtab.Method_scope.get_all scope)
  in
  let vars = List.map (fun (name, b) -> var_of_binding name b) in
  (vars formals, vars locals)

let check_method symbols owner class_scope (m : Ast.Method.t) : Method.t =
  let sg =
    Symtab.Class_scope.get_method_sig class_scope ~name:m.name
    |> require ~loc:m.loc "missing method signature"
  in
  let scope =
    Symtab.Class_scope.get_method_scope class_scope ~name:m.name
    |> require ~loc:m.loc "missing method scope"
  in
  let ctx = { symbols; owner; scope; return_ty = Some sg.ret } in
  let formals, locals = frame_vars scope in
  {
    target = method_ref m.name sg;
    formals;
    locals;
    body = Source (check_block ctx m.body);
    loc = m.loc;
  }

let check_constructor symbols owner class_scope (c : Ast.Constructor.t) :
    Constructor.t =
  let arity = List.length c.formals in
  let scope =
    Symtab.Class_scope.get_constructor_scope class_scope ~arity
    |> require ~loc:c.loc "missing constructor scope"
  in
  let ctx = { symbols; owner; scope; return_ty = None } in
  let target = constructor_ref ctx ~loc:c.loc owner arity in
  let formals, locals = frame_vars scope in
  let delegate =
    Option.map
      (fun (Ast.Constructor.This args | Super args) ->
        let target =
          match
            Symtab.Class_scope.get_delegation class_scope ~arity
            |> require ~loc:c.loc "missing resolved delegation target"
          with
          | Sibling arity -> constructor_ref ctx ~loc:c.loc owner arity
          | Parent arity ->
              let parent =
                Symtab.Class_scope.get_parent class_scope
                |> require ~loc:c.loc "super delegation without a parent"
              in
              constructor_ref ctx ~loc:c.loc parent arity
        in
        let actuals =
          check_actuals ctx ~loc:c.loc
            ~context:("delegation in '" ^ owner ^ "'")
            target.params args
        in
        { Constructor.target; actuals; loc = c.loc })
      c.delegate
  in
  {
    target;
    formals;
    locals;
    delegate;
    body = List.map (check_stmt ctx) c.stmts;
    loc = c.loc;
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
  if
    not
      (List.equal Ty.equal target.params
         (List.map (fun (f : Field.t) -> f.ty) fields))
  then internal ~loc "implicit constructor signature disagrees with fields";
  let formals, locals = frame_vars scope in
  let body =
    List.map
      (fun (field : Field.t) ->
        let value : Ast.Expr.t = { desc = Var field.name; loc = field.loc } in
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
            List.find_opt (fun (c : Ast.Class.t) -> c.name = owner) classes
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
