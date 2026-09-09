open Liveoak_support
open Liveoak_frontend

let string_of_ty = Ast_printer.string_of_ty

(* The one notion of type compatibility. LO-3 subtyping and null land here. *)
let compatible ~(expected : Ast.ty) (actual : Ast.ty) : bool = actual = expected

let mismatch ?(code = Error_code.E_TYPE_MISMATCH) ~(loc : Loc.t)
    ~(context : string) ~(expected : Ast.ty) ~(actual : Ast.ty) : 'a =
  Diag.errorf ~code ~loc "%s has type %s; expected %s" context
    (string_of_ty actual) (string_of_ty expected)

let expect ?code ~(loc : Loc.t) ~(context : string) (expected : Ast.ty)
    (actual : Ast.ty) : unit =
  if not (compatible ~expected actual) then
    mismatch ?code ~loc ~context ~expected ~actual

let var_of_binding (name : string) (b : Symtab.binding) : Typed_ast.var =
  { name; slot = b.slot; vty = b.ty; vloc = b.loc }

let lookup_var (sc : Symtab.scope) ~(loc : Loc.t) (name : string) :
    Typed_ast.var =
  match Symtab.lookup_var sc name with
  | Some b -> var_of_binding name b
  | None ->
      Diag.errorf ~code:Error_code.E_TYPE_CHECK_OTHER ~loc
        "internal error: unresolved variable '%s' reached type checking" name

let lookup_func (st : Symtab.t) ~(loc : Loc.t) (name : string) : Symtab.func_sig
    =
  match Symtab.lookup_func st name with
  | Some signature -> signature
  | None ->
      Diag.errorf ~code:Error_code.E_TYPE_CHECK_OTHER ~loc
        "internal error: unresolved method '%s' reached type checking" name

(* Operand types select the monomorphic operator and its result type. *)
let resolve_binary ~(loc : Loc.t) (op : Ast.binop) (left : Ast.ty)
    (right : Ast.ty) : Typed_ast.binop * Ast.ty =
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
  | Eq, TBool, TBool -> (Beq, TBool)
  | And, TBool, TBool -> (And, TBool)
  | Or, TBool, TBool -> (Or, TBool)
  | _ ->
      Diag.errorf ~code:Error_code.E_BINOP_TYPE_MISMATCH ~loc
        "operator '%s' cannot be applied to %s and %s"
        (Ast_printer.string_of_binop op)
        (string_of_ty left) (string_of_ty right)

let resolve_unary ~(loc : Loc.t) (op : Ast.unop) (operand : Ast.ty) :
    Typed_ast.unop * Ast.ty =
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

let rec check_expr (st : Symtab.t) (sc : Symtab.scope) (e : Ast.expr) :
    Typed_ast.expr =
  let desc, ty =
    match e.desc with
    | Lit (LInt _ as literal) -> (Typed_ast.Lit literal, Ast.TInt)
    | Lit (LBool _ as literal) -> (Typed_ast.Lit literal, Ast.TBool)
    | Lit (LString _ as literal) -> (Typed_ast.Lit literal, Ast.TString)
    | Var name ->
        let v = lookup_var sc ~loc:e.eloc name in
        (Typed_ast.Var v, v.vty)
    | This | Null | New _ | MethodCall _ ->
        Diag.errorf ~code:Error_code.E_TYPE_CHECK_OTHER ~loc:e.eloc
          "LO-3 type checking is not implemented"
    | Call (name, args) ->
        let signature = lookup_func st ~loc:e.eloc name in
        let args = List.map (check_expr st sc) args in
        let expected_count = List.length signature.formals in
        let actual_count = List.length args in
        if actual_count <> expected_count then
          Diag.errorf ~code:Error_code.E_ARITY_MISMATCH ~loc:e.eloc
            "method '%s' expects %d argument%s but received %d" name
            expected_count
            (if expected_count = 1 then "" else "s")
            actual_count;
        List.iteri
          (fun i (expected_ty, (actual : Typed_ast.expr)) ->
            expect ~code:Error_code.E_ACTUAL_TYPE_MISMATCH ~loc:actual.eloc
              ~context:
                (Printf.sprintf "argument %d of method '%s'" (i + 1) name)
              expected_ty actual.ty)
          (List.combine signature.formals args);
        (Typed_ast.Call (name, args), signature.ret)
    | Unary (op, operand) ->
        let operand = check_expr st sc operand in
        let op, ty = resolve_unary ~loc:e.eloc op operand.ty in
        (Typed_ast.Unary (op, operand), ty)
    | Binary (op, left, right) ->
        let left = check_expr st sc left in
        let right = check_expr st sc right in
        let op, ty = resolve_binary ~loc:e.eloc op left.ty right.ty in
        (Typed_ast.Binary (op, left, right), ty)
    | Cond (condition, yes, no) ->
        let condition = check_expr st sc condition in
        expect ~loc:condition.eloc ~context:"conditional condition" TBool
          condition.ty;
        let yes = check_expr st sc yes in
        let no = check_expr st sc no in
        if not (compatible ~expected:yes.ty no.ty) then
          Diag.errorf ~code:Error_code.E_CONDITIONAL_TYPE_MISMATCH ~loc:e.eloc
            "conditional branches have different types: %s and %s"
            (string_of_ty yes.ty) (string_of_ty no.ty);
        (Typed_ast.Cond (condition, yes, no), yes.ty)
  in
  { Typed_ast.desc; ty; eloc = e.eloc }

let rec check_stmt (st : Symtab.t) (sc : Symtab.scope) ~(return_ty : Ast.ty)
    (s : Ast.stmt) : Typed_ast.stmt =
  let desc =
    match s.desc with
    | Assign (name, value) ->
        let target = lookup_var sc ~loc:s.sloc name in
        let value = check_expr st sc value in
        expect ~code:Error_code.E_ASSIGN_TYPE_MISMATCH ~loc:s.sloc
          ~context:(Printf.sprintf "assignment to '%s'" name)
          target.vty value.ty;
        Typed_ast.Assign (target, value)
    | If (condition, yes, no) ->
        let condition = check_expr st sc condition in
        expect ~loc:condition.eloc ~context:"if condition" TBool condition.ty;
        Typed_ast.If
          ( condition,
            check_block st sc ~return_ty yes,
            check_block st sc ~return_ty no )
    | While (condition, body) ->
        let condition = check_expr st sc condition in
        expect ~loc:condition.eloc ~context:"while condition" TBool condition.ty;
        Typed_ast.While (condition, check_block st sc ~return_ty body)
    | Return value ->
        let value = check_expr st sc value in
        expect ~code:Error_code.E_RETURN_TYPE_MISMATCH ~loc:s.sloc
          ~context:"return expression" return_ty value.ty;
        Typed_ast.Return value
    | CallStmt _ | ThisCtor _ ->
        Diag.errorf ~code:Error_code.E_TYPE_CHECK_OTHER ~loc:s.sloc
          "LO-3 type checking is not implemented"
    | Break -> Typed_ast.Break
    | Skip -> Typed_ast.Skip
  in
  { Typed_ast.desc; sloc = s.sloc }

(* Declarations are already in the scope; only the statements remain. *)
and check_block (st : Symtab.t) (sc : Symtab.scope) ~(return_ty : Ast.ty)
    (block : Ast.block) : Typed_ast.block =
  Nonempty.map (check_stmt st sc ~return_ty) block.stmts

let check_method (st : Symtab.t) (m : Ast.method_decl) : Typed_ast.method_decl =
  let sc = Symtab.scope_of st (Symtab.key_of_method m) in
  let formals, locals =
    List.partition
      (fun (_, (b : Symtab.binding)) -> b.kind = Formal)
      (Symtab.vars sc)
  in
  let vars = List.map (fun (name, b) -> var_of_binding name b) in
  {
    ret = m.ret;
    mname = m.mname;
    formals = vars formals;
    locals = vars locals;
    body = check_block st sc ~return_ty:m.ret m.body;
    mloc = m.mloc;
  }

let run ((program, st) : Ast.t * Symtab.t) : Typed_ast.t =
  match program with
  | Ast.Program methods -> Typed_ast.Program (List.map (check_method st) methods)
  | ClassProgram _ ->
      Diag.errorf ~code:Error_code.E_TYPE_CHECK_OTHER
        "LO-3 type checking is not implemented"

let pass : (Ast.t * Symtab.t, Typed_ast.t) Pass.t =
  Pass.make ~name:"typecheck" ~sentinel:Error_code.E_TYPE_CHECK_OTHER
    ~pp:Typed_ast.dump
    ~pp_in:(fun ppf (ast, _) -> Ast_printer.dump ppf ast)
    run
