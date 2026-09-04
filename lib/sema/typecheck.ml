open Liveoak_support
open Liveoak_frontend

let string_of_ty = Ast_printer.string_of_ty

let mismatch ?(code = Error_code.E_TYPE_MISMATCH) ~(loc : Loc.t)
    ~(context : string) ~(expected : Ast.ty) ~(actual : Ast.ty) : 'a =
  Diag.errorf ~code ~loc
    "%s has type %s; expected %s" context (string_of_ty actual)
    (string_of_ty expected)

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

let rec infer_expr (st : Symtab.t) (sc : Symtab.scope) (e : Ast.expr) : Ast.ty =
  match e.desc with
  | Lit (LInt _) -> TInt
  | Lit (LBool _) -> TBool
  | Lit (LString _) -> TString
  | Var name -> lookup_var sc ~loc:e.eloc name
  | Call (name, args) ->
      let signature = lookup_func st ~loc:e.eloc name in
      let actuals = List.map (infer_expr st sc) args in
      let expected_count = List.length signature.formals in
      let actual_count = List.length actuals in
      if actual_count <> expected_count then
        Diag.errorf ~code:Error_code.E_ARITY_MISMATCH ~loc:e.eloc
          "method '%s' expects %d argument%s but received %d" name expected_count
          (if expected_count = 1 then "" else "s") actual_count;
      List.iteri
        (fun i (expected_ty, actual_ty) ->
          expect ~code:Error_code.E_ACTUAL_TYPE_MISMATCH
            ~loc:(List.nth args i).eloc
            ~context:(Printf.sprintf "argument %d of method '%s'" (i + 1) name)
            expected_ty actual_ty)
        (List.combine signature.formals actuals);
      signature.ret
  | Unary (Neg, operand) -> (
      match infer_expr st sc operand with
      | (TInt | TString) as ty -> ty
      | actual ->
          Diag.errorf ~code:Error_code.E_UNOP_TYPE_MISMATCH ~loc:e.eloc
            "operator '~' cannot be applied to %s" (string_of_ty actual))
  | Unary (Not, operand) ->
      let actual = infer_expr st sc operand in
      expect ~code:Error_code.E_UNOP_TYPE_MISMATCH ~loc:e.eloc
        ~context:"operand of '!'" TBool actual;
      TBool
  | Binary (op, left, right) ->
      let left_ty = infer_expr st sc left in
      let right_ty = infer_expr st sc right in
      infer_binary ~loc:e.eloc op left_ty right_ty
  | Cond (condition, yes, no) ->
      let condition_ty = infer_expr st sc condition in
      expect ~loc:condition.eloc ~context:"conditional condition" TBool
        condition_ty;
      let yes_ty = infer_expr st sc yes in
      let no_ty = infer_expr st sc no in
      if yes_ty <> no_ty then
        Diag.errorf ~code:Error_code.E_CONDITIONAL_TYPE_MISMATCH ~loc:e.eloc
          "conditional branches have different types: %s and %s"
          (string_of_ty yes_ty) (string_of_ty no_ty);
      yes_ty

and infer_binary ~(loc : Loc.t) (op : Ast.binop) (left : Ast.ty)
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

let rec check_stmt (st : Symtab.t) (sc : Symtab.scope)
    ~(return_ty : Ast.ty) (s : Ast.stmt) : unit =
  match s.desc with
  | Assign (name, value) ->
      let expected = lookup_var sc ~loc:s.sloc name in
      let actual = infer_expr st sc value in
      expect ~code:Error_code.E_ASSIGN_TYPE_MISMATCH ~loc:s.sloc
        ~context:(Printf.sprintf "assignment to '%s'" name) expected actual
  | If (condition, yes, no) ->
      let actual = infer_expr st sc condition in
      expect ~loc:condition.eloc ~context:"if condition" TBool actual;
      check_block st sc ~return_ty yes;
      check_block st sc ~return_ty no
  | While (condition, body) ->
      let actual = infer_expr st sc condition in
      expect ~loc:condition.eloc ~context:"while condition" TBool actual;
      check_block st sc ~return_ty body
  | Return value ->
      let actual = infer_expr st sc value in
      expect ~code:Error_code.E_RETURN_TYPE_MISMATCH ~loc:s.sloc
        ~context:"return expression" return_ty actual
  | Break | Skip -> ()

and check_block (st : Symtab.t) (sc : Symtab.scope) ~(return_ty : Ast.ty)
    (block : Ast.block) : unit =
  Nonempty.iter (check_stmt st sc ~return_ty) block.stmts

let run ((Ast.Program methods as program, st) : Ast.t * Symtab.t) :
    Ast.t * Symtab.t =
  List.iter
    (fun (m : Ast.method_decl) ->
      let sc = Symtab.scope_of st (Symtab.key_of_method m) in
      check_block st sc ~return_ty:m.ret m.body)
    methods;
  (program, st)

let pass : (Ast.t * Symtab.t, Ast.t * Symtab.t) Pass.t =
  Pass.make ~name:"typecheck" ~sentinel:Error_code.E_TYPE_CHECK_OTHER
    ~pp:(fun ppf (ast, _) -> Ast_printer.dump ppf ast)
    ~pp_in:(fun ppf (ast, _) -> Ast_printer.dump ppf ast)
    run
