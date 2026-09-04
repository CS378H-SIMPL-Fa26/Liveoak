open Liveoak_support
open Liveoak_frontend

let string_of_ty = Ast_printer.string_of_ty

let mismatch ?(code = Error_code.E_TYPE_MISMATCH) ~(loc : Loc.t)
    ~(context : string) ~(expected : Ast.ty) ~(actual : Ast.ty) : 'a =
  Diag.errorf ~code ~loc "%s has type %s; expected %s" context
    (string_of_ty actual) (string_of_ty expected)

let expect ?code ~(loc : Loc.t) ~(context : string) (expected : Ast.ty)
    (actual : Ast.ty) : unit =
  if actual <> expected then mismatch ?code ~loc ~context ~expected ~actual

let lookup_var (sc : Symtab.scope) ~(loc : Loc.t) (name : string) : Ast.ty =
  match Symtab.lookup_var sc name with
  | Some binding -> binding.ty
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

let invalid_operands ~(loc : Loc.t) (op : Ast.binop) (left : Ast.ty)
    (right : Ast.ty) : 'a =
  Diag.errorf ~code:Error_code.E_BINOP_TYPE_MISMATCH ~loc
    "operator '%s' cannot be applied to %s and %s"
    (Ast_printer.string_of_binop op) (string_of_ty left) (string_of_ty right)

let infer_binary ~(loc : Loc.t) (op : Ast.binop) (left : Ast.ty)
    (right : Ast.ty) : Ast.ty =
  match (op, left, right) with
  | (Add, TInt, TInt)
  | (Sub, TInt, TInt)
  | (Mul, TInt, TInt)
  | (Div, TInt, TInt)
  | (Mod, TInt, TInt) ->
      TInt
  | Add, TString, TString | Mul, TString, TInt -> TString
  | (And, TBool, TBool) | (Or, TBool, TBool) -> TBool
  | (Lt, TInt, TInt)
  | (Gt, TInt, TInt)
  | (Lt, TString, TString)
  | (Gt, TString, TString)
  | (Eq, TInt, TInt)
  | (Eq, TBool, TBool)
  | (Eq, TString, TString) ->
      TBool
  | _ -> invalid_operands ~loc op left right

let rec check_expr (st : Symtab.t) (sc : Symtab.scope) (e : Ast.expr) :
    Typed_ast.expr =
  let desc, ty =
    match e.desc with
    | Lit (LInt _ as literal) -> (Typed_ast.Lit literal, Ast.TInt)
    | Lit (LBool _ as literal) -> (Typed_ast.Lit literal, Ast.TBool)
    | Lit (LString _ as literal) -> (Typed_ast.Lit literal, Ast.TString)
    | Var name -> (Typed_ast.Var name, lookup_var sc ~loc:e.eloc name)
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
              ~context:(Printf.sprintf "argument %d of method '%s'" (i + 1) name)
              expected_ty actual.ty)
          (List.combine signature.formals args);
        (Typed_ast.Call (name, args), signature.ret)
    | Unary (Neg, operand) ->
        let operand = check_expr st sc operand in
        let ty =
          match operand.ty with
          | (TInt | TString) as ty -> ty
          | actual ->
              Diag.errorf ~code:Error_code.E_UNOP_TYPE_MISMATCH ~loc:e.eloc
                "operator '~' cannot be applied to %s" (string_of_ty actual)
        in
        (Typed_ast.Unary (Neg, operand), ty)
    | Unary (Not, operand) ->
        let operand = check_expr st sc operand in
        expect ~code:Error_code.E_UNOP_TYPE_MISMATCH ~loc:e.eloc
          ~context:"operand of '!'" TBool operand.ty;
        (Typed_ast.Unary (Not, operand), TBool)
    | Binary (op, left, right) ->
        let left = check_expr st sc left in
        let right = check_expr st sc right in
        let ty = infer_binary ~loc:e.eloc op left.ty right.ty in
        (Typed_ast.Binary (op, left, right), ty)
    | Cond (condition, yes, no) ->
        let condition = check_expr st sc condition in
        expect ~loc:condition.eloc ~context:"conditional condition" TBool
          condition.ty;
        let yes = check_expr st sc yes in
        let no = check_expr st sc no in
        if yes.ty <> no.ty then
          Diag.errorf ~code:Error_code.E_CONDITIONAL_TYPE_MISMATCH ~loc:e.eloc
            "conditional branches have different types: %s and %s"
            (string_of_ty yes.ty) (string_of_ty no.ty);
        (Typed_ast.Cond (condition, yes, no), yes.ty)
  in
  { Typed_ast.desc; ty; eloc = e.eloc }

let rec check_stmt (st : Symtab.t) (sc : Symtab.scope)
    ~(return_ty : Ast.ty) (s : Ast.stmt) : Typed_ast.stmt =
  let desc =
    match s.desc with
    | Assign (name, value) ->
        let expected = lookup_var sc ~loc:s.sloc name in
        let value = check_expr st sc value in
        expect ~code:Error_code.E_ASSIGN_TYPE_MISMATCH ~loc:s.sloc
          ~context:(Printf.sprintf "assignment to '%s'" name) expected value.ty;
        Typed_ast.Assign (name, value)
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
    | Break -> Typed_ast.Break
    | Skip -> Typed_ast.Skip
  in
  { Typed_ast.desc; sloc = s.sloc }

and check_block (st : Symtab.t) (sc : Symtab.scope) ~(return_ty : Ast.ty)
    (block : Ast.block) : Typed_ast.block =
  let copy_decl (decl : Ast.var_decl) : Typed_ast.var_decl =
    { vty = decl.vty; names = decl.names; dloc = decl.dloc }
  in
  {
    bdecls = List.map copy_decl block.bdecls;
    stmts = Nonempty.map (check_stmt st sc ~return_ty) block.stmts;
  }

let check_method (st : Symtab.t) (m : Ast.method_decl) : Typed_ast.method_decl =
  let sc = Symtab.scope_of st (Symtab.key_of_method m) in
  let copy_formal (formal : Ast.formal) : Typed_ast.formal =
    { fty = formal.fty; fname = formal.fname; floc = formal.floc }
  in
  {
    ret = m.ret;
    mname = m.mname;
    formals = List.map copy_formal m.formals;
    body = check_block st sc ~return_ty:m.ret m.body;
    mloc = m.mloc;
  }

let run ((Ast.Program methods, st) : Ast.t * Symtab.t) : Typed_ast.t =
  Typed_ast.Program (List.map (check_method st) methods)

let pass : (Ast.t * Symtab.t, Typed_ast.t) Pass.t =
  Pass.make ~name:"typecheck" ~sentinel:Error_code.E_TYPE_CHECK_OTHER
    ~pp:Typed_ast.dump
    ~pp_in:(fun ppf (ast, _) -> Ast_printer.dump ppf ast)
    run
