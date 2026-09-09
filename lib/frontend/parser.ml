open Liveoak_support

let syntax_error : loc:Loc.t -> ('a, Format.formatter, unit, 'b) format4 -> 'a =
 fun ~loc fmt -> Diag.errorf ~code:Error_code.E_PARSE_PHASE_OTHER ~loc fmt

let mk_expr ~(loc : Loc.t) (desc : Ast.expr_kind) : Ast.expr =
  { desc; eloc = loc }

let mk_stmt ~(loc : Loc.t) (desc : Ast.stmt_kind) : Ast.stmt =
  { desc; sloc = loc }

let mk_var_decl ~(ty : Ast.ty) ~(names : (string * Loc.t) Nonempty.t)
    ~(loc : Loc.t) : Ast.var_decl =
  { vty = ty; names; dloc = loc }

let keyword_text : Token.t -> string option = function
  | TRUE -> Some "true"
  | FALSE -> Some "false"
  | KW_INT -> Some "int"
  | KW_BOOL -> Some "bool"
  | KW_STRING -> Some "String"
  | KW_IF -> Some "if"
  | KW_ELSE -> Some "else"
  | KW_WHILE -> Some "while"
  | KW_BREAK -> Some "break"
  | KW_RETURN -> Some "return"
  | KW_CLASS -> Some "class"
  | KW_EXTENDS -> Some "extends"
  | KW_THIS -> Some "this"
  | KW_SUPER -> Some "super"
  | KW_NEW -> Some "new"
  | KW_NULL -> Some "null"
  | KW_INSTANCEOF -> Some "instanceof"
  | KW_VOID -> Some "void"
  | _ -> None

(* How a token reads in an error message. *)
let describe : Token.t -> string = function
  | INT _ -> "an integer literal"
  | STRING _ -> "a string literal"
  | IDENT s -> Printf.sprintf "identifier '%s'" s
  | EOF -> "end of input"
  | t -> (
      match keyword_text t with
      | Some kw -> Printf.sprintf "keyword '%s'" kw
      | None ->
          let sym =
            match t with
            | Token.LBRACE -> "{"
            | RBRACE -> "}"
            | LBRACKET -> "["
            | RBRACKET -> "]"
            | LPAREN -> "("
            | RPAREN -> ")"
            | DOT -> "."
            | SEMI -> ";"
            | COMMA -> ","
            | QUESTION -> "?"
            | COLON -> ":"
            | PLUS -> "+"
            | MINUS -> "-"
            | STAR -> "*"
            | SLASH -> "/"
            | PERCENT -> "%"
            | AMP -> "&"
            | BAR -> "|"
            | LT -> "<"
            | GT -> ">"
            | EQ -> "="
            | TILDE -> "~"
            | BANG -> "!"
            | INT _ | STRING _ | IDENT _ | EOF | TRUE | FALSE | KW_INT | KW_BOOL
            | KW_STRING | KW_IF | KW_ELSE | KW_WHILE | KW_BREAK | KW_RETURN
            | KW_CLASS | KW_EXTENDS | KW_THIS | KW_SUPER | KW_NEW | KW_NULL
            | KW_INSTANCEOF | KW_VOID ->
                assert false
          in
          Printf.sprintf "'%s'" sym)

let expect (lx : Lexer.t) (tok : Token.t) : unit =
  let t, loc = Lexer.next lx in
  if t <> tok then
    syntax_error ~loc "expected %s but found %s" (describe tok) (describe t)

let ident (lx : Lexer.t) : string * Loc.t =
  match Lexer.next lx with
  | Token.IDENT s, loc -> (s, loc)
  | t, loc -> (
      match keyword_text t with
      | Some kw ->
          Diag.errorf ~code:Error_code.E_RESERVED_KEYWORD_AS_IDENTIFIER ~loc
            "reserved keyword '%s' cannot be used as an identifier" kw
      | None ->
          syntax_error ~loc "expected an identifier but found %s" (describe t))

let ty_of_token : Token.t -> Ast.ty option = function
  | KW_INT -> Some TInt
  | KW_BOOL -> Some TBool
  | KW_STRING -> Some TString
  | _ -> None

let parse_ty (lx : Lexer.t) ~(allow_void : bool) : Ast.ty * Loc.t =
  match Lexer.next lx with
  | tok, loc -> (
      match ty_of_token tok with
      | Some ty -> (ty, loc)
      | None -> (
          match tok with
          | Token.IDENT name -> (TClass name, loc)
          | Token.KW_VOID when allow_void -> (TVoid, loc)
          | _ -> syntax_error ~loc "expected a type but found %s" (describe tok)))

let binop_of_token : Token.t -> Ast.binop option = function
  | PLUS -> Some Add
  | MINUS -> Some Sub
  | STAR -> Some Mul
  | SLASH -> Some Div
  | PERCENT -> Some Mod
  | AMP -> Some And
  | BAR -> Some Or
  | LT -> Some Lt
  | GT -> Some Gt
  | EQ -> Some Eq
  | _ -> None

let skip (lx : Lexer.t) : unit = ignore (Lexer.next lx : Token.t * Loc.t)

let rec expr (lx : Lexer.t) : Ast.expr =
  match Lexer.peek lx with
  | Token.INT n, loc ->
      skip lx;
      mk_expr ~loc (Lit (LInt n))
  | Token.STRING s, loc ->
      skip lx;
      mk_expr ~loc (Lit (LString s))
  | Token.TRUE, loc ->
      skip lx;
      mk_expr ~loc (Lit (LBool true))
  | Token.FALSE, loc ->
      skip lx;
      mk_expr ~loc (Lit (LBool false))
  | Token.IDENT x, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.DOT, _ -> method_call lx ~loc (RVar x)
      | Token.LPAREN, _ ->
          skip lx;
          let args = actuals lx in
          expect lx Token.RPAREN;
          mk_expr ~loc (Call (x, args))
      | _ -> mk_expr ~loc (Var x))
  | Token.KW_THIS, loc ->
      skip lx;
      (match Lexer.peek lx with
      | Token.DOT, _ -> method_call lx ~loc RThis
      | _ -> mk_expr ~loc This)
  | Token.KW_NULL, loc ->
      skip lx;
      mk_expr ~loc Null
  | Token.KW_NEW, loc ->
      skip lx;
      let name, _ = ident lx in
      expect lx Token.LPAREN;
      let args = actuals lx in
      expect lx Token.RPAREN;
      mk_expr ~loc (New (name, args))
  | Token.LPAREN, lparen_loc ->
      skip lx;
      let inner = paren_expr lx lparen_loc in
      (match Lexer.peek lx with
      | Token.DOT, _ -> method_call lx ~loc:lparen_loc (RExpr inner)
      | _ -> inner)
  | t, loc ->
      syntax_error ~loc "expected an expression but found %s" (describe t)

(* The argument list of a call, without its parentheses; may be empty. *)
and actuals (lx : Lexer.t) : Ast.expr list =
  match Lexer.peek lx with
  | Token.RPAREN, _ -> []
  | _ ->
      let first = expr lx in
      let rec more acc =
        match Lexer.peek lx with
        | Token.COMMA, _ ->
            skip lx;
            more (expr lx :: acc)
        | _ -> List.rev acc
      in
      first :: more []

and method_call (lx : Lexer.t) ~(loc : Loc.t) (receiver : Ast.receiver) :
    Ast.expr =
  expect lx Token.DOT;
  let name, _ = ident lx in
  expect lx Token.LPAREN;
  let args = actuals lx in
  expect lx Token.RPAREN;
  mk_expr ~loc (MethodCall (receiver, name, args))

and paren_expr (lx : Lexer.t) (lparen_loc : Loc.t) : Ast.expr =
  match Lexer.peek lx with
  | Token.TILDE, _ ->
      skip lx;
      let e = expr lx in
      expect lx Token.RPAREN;
      mk_expr ~loc:lparen_loc (Unary (Neg, e))
  | Token.BANG, _ ->
      skip lx;
      let e = expr lx in
      expect lx Token.RPAREN;
      mk_expr ~loc:lparen_loc (Unary (Not, e))
  | _ -> (
      let e1 = expr lx in
      match Lexer.next lx with
      | Token.QUESTION, _ ->
          let e2 = expr lx in
          expect lx Token.COLON;
          let e3 = expr lx in
          expect lx Token.RPAREN;
          mk_expr ~loc:lparen_loc (Cond (e1, e2, e3))
      | Token.RPAREN, _ -> e1 (* grouping: no AST node *)
      | t, loc -> (
          match binop_of_token t with
          | Some op ->
              let e2 = expr lx in
              expect lx Token.RPAREN;
              mk_expr ~loc:lparen_loc (Binary (op, e1, e2))
          | None ->
              syntax_error ~loc
                "expected '?', a binary operator, or ')' but found %s"
                (describe t)))

let var_decl ?(lo3 = false) (lx : Lexer.t) : Ast.var_decl =
  let ty, loc =
    if lo3 then parse_ty lx ~allow_void:false
    else
      let tok, loc = Lexer.next lx in
      match ty_of_token tok with
      | Some ty -> (ty, loc)
      | None -> syntax_error ~loc "expected a type but found %s" (describe tok)
  in
  let first = ident lx in
  let rec more acc =
    match Lexer.peek lx with
    | Token.COMMA, _ ->
        skip lx;
        more (ident lx :: acc)
    | _ -> List.rev acc
  in
  let rest = more [] in
  expect lx Token.SEMI;
  mk_var_decl ~ty ~names:Nonempty.(first :: rest) ~loc

let var_decls ?(lo3 = false) (lx : Lexer.t) : Ast.var_decl list =
  let rec loop acc =
    match Lexer.peek lx with
    | tok, _ when Option.is_some (ty_of_token tok) ->
        loop (var_decl ~lo3 lx :: acc)
    | Token.IDENT _, _ when lo3 -> (
        match Lexer.peek2 lx with
        | Token.IDENT _, _ -> loop (var_decl ~lo3 lx :: acc)
        | _ -> List.rev acc)
    | _ -> List.rev acc
  in
  loop []

let rec stmt ?(lo3 = false) (lx : Lexer.t) : Ast.stmt =
  match Lexer.peek lx with
  | Token.SEMI, loc ->
      skip lx;
      mk_stmt ~loc Skip
  | Token.KW_IF, loc ->
      skip lx;
      expect lx Token.LPAREN;
      let cond = expr lx in
      expect lx Token.RPAREN;
      let then_ = block ~lo3 lx in
      expect lx Token.KW_ELSE;
      let else_ = block ~lo3 lx in
      mk_stmt ~loc (If (cond, then_, else_))
  | Token.KW_WHILE, loc ->
      skip lx;
      expect lx Token.LPAREN;
      let cond = expr lx in
      expect lx Token.RPAREN;
      let body = block ~lo3 lx in
      mk_stmt ~loc (While (cond, body))
  | Token.KW_BREAK, loc ->
      skip lx;
      expect lx Token.SEMI;
      mk_stmt ~loc Break
  | Token.KW_RETURN, loc ->
      skip lx;
      let e = expr lx in
      expect lx Token.SEMI;
      mk_stmt ~loc (Return e)
  | Token.IDENT x, loc ->
      skip lx;
      (match Lexer.peek lx with
      | Token.EQ, _ ->
          skip lx;
          let e = expr lx in
          expect lx Token.SEMI;
          mk_stmt ~loc (Assign (x, e))
      | Token.DOT, _ -> call_stmt lx ~loc (RVar x)
      | tok, found when not lo3 ->
          syntax_error ~loc:found "expected '=' but found %s" (describe tok)
      | tok, found ->
          syntax_error ~loc:found "expected '=' or '.' but found %s"
            (describe tok))
  | Token.KW_THIS, loc ->
      skip lx;
      (match Lexer.peek lx with
      | Token.LPAREN, _ ->
          skip lx;
          let args = actuals lx in
          expect lx Token.RPAREN;
          expect lx Token.SEMI;
          mk_stmt ~loc (ThisCtor args)
      | Token.DOT, _ -> call_stmt lx ~loc RThis
      | tok, found ->
          syntax_error ~loc:found "expected '(' or '.' but found %s"
            (describe tok))
  | Token.LPAREN, loc ->
      let call = expr lx in
      expect lx Token.SEMI;
      (match call.desc with
      | MethodCall (receiver, name, args) ->
          mk_stmt ~loc (CallStmt (receiver, name, args))
      | _ -> syntax_error ~loc "only a method call may be used as a statement")
  | t, loc -> syntax_error ~loc "expected a statement but found %s" (describe t)

and call_stmt (lx : Lexer.t) ~(loc : Loc.t) (receiver : Ast.receiver) : Ast.stmt
    =
  let call = method_call lx ~loc receiver in
  expect lx Token.SEMI;
  match call.desc with
  | MethodCall (receiver, name, args) ->
      mk_stmt ~loc (CallStmt (receiver, name, args))
  | _ -> assert false

and block ?(lo3 = false) (lx : Lexer.t) : Ast.block =
  expect lx Token.LBRACE;
  let bdecls = var_decls ~lo3 lx in
  (match Lexer.peek lx with
  | Token.RBRACE, loc ->
      syntax_error ~loc "a block must contain at least one statement"
  | _ -> ());
  let first = stmt ~lo3 lx in
  let rec more acc =
    match Lexer.peek lx with
    | Token.RBRACE, _ -> List.rev acc
    | _ -> more (stmt ~lo3 lx :: acc)
  in
  let rest = more [] in
  expect lx Token.RBRACE;
  { bdecls; stmts = Nonempty.(first :: rest) }

let formals ?(lo3 = false) (lx : Lexer.t) : Ast.formal list =
  let formal () : Ast.formal =
    let fty, _ =
      if lo3 then parse_ty lx ~allow_void:false
      else
        let tok, loc = Lexer.next lx in
        match ty_of_token tok with
        | Some ty -> (ty, loc)
        | None -> syntax_error ~loc "expected a type but found %s" (describe tok)
    in
    let fname, floc = ident lx in
    { Ast.fty; fname; floc }
  in
  match Lexer.peek lx with
  | Token.RPAREN, _ -> []
  | _ ->
      let first = formal () in
      let rec more acc =
        match Lexer.peek lx with
        | Token.COMMA, _ ->
            skip lx;
            more (formal () :: acc)
        | _ -> List.rev acc
      in
      first :: more []

let method_decl ?(lo3 = false) (lx : Lexer.t) : Ast.method_decl =
  let ret, loc =
    if lo3 then parse_ty lx ~allow_void:true
    else
      let tok, loc = Lexer.next lx in
      match ty_of_token tok with
      | Some ty -> (ty, loc)
      | None ->
          syntax_error ~loc "expected a method declaration but found %s"
            (describe tok)
  in
  let mname, _ = ident lx in
  expect lx Token.LPAREN;
  let formals = formals ~lo3 lx in
  expect lx Token.RPAREN;
  let body = block ~lo3 lx in
  { Ast.ret; mname; formals; body; mloc = loc }

let constructor_decl (lx : Lexer.t) : Ast.constructor_decl =
  let cname, cloc = ident lx in
  expect lx Token.LPAREN;
  let formals = formals ~lo3:true lx in
  expect lx Token.RPAREN;
  let body = block ~lo3:true lx in
  { Ast.cname; formals; body; cloc }

let class_decl (lx : Lexer.t) : Ast.class_decl =
  let _, cloc = Lexer.next lx in
  let cname, _ = ident lx in
  expect lx Token.LPAREN;
  let fields = var_decls ~lo3:true lx in
  expect lx Token.RPAREN;
  let constructors =
    match Lexer.peek lx with
    | Token.LBRACKET, _ ->
        skip lx;
        (match Lexer.peek lx with
        | Token.RBRACKET, loc ->
            syntax_error ~loc "an explicit constructor section cannot be empty"
        | _ -> ());
        let rec loop acc =
          match Lexer.peek lx with
          | Token.RBRACKET, _ -> List.rev acc
          | _ -> loop (constructor_decl lx :: acc)
        in
        let result = loop [] in
        expect lx Token.RBRACKET;
        Some result
    | _ -> None
  in
  expect lx Token.LBRACE;
  let rec methods acc =
    match Lexer.peek lx with
    | Token.RBRACE, _ -> List.rev acc
    | _ -> methods (method_decl ~lo3:true lx :: acc)
  in
  let methods = methods [] in
  expect lx Token.RBRACE;
  { Ast.cname; fields; constructors; methods; cloc }

let rec validate_lo3_expr (e : Ast.expr) : unit =
  let args values = List.iter validate_lo3_expr values in
  match e.desc with
  | Call _ ->
      syntax_error ~loc:e.eloc
        "LO-3 method calls require an object receiver"
  | New (_, values) -> args values
  | MethodCall (receiver, _, values) ->
      validate_lo3_receiver receiver;
      args values
  | Unary (_, operand) -> validate_lo3_expr operand
  | Binary (_, left, right) ->
      validate_lo3_expr left;
      validate_lo3_expr right
  | Cond (condition, yes, no) ->
      validate_lo3_expr condition;
      validate_lo3_expr yes;
      validate_lo3_expr no
  | Lit _ | Var _ | This | Null -> ()

and validate_lo3_receiver = function
  | Ast.RExpr expr -> validate_lo3_expr expr
  | RVar _ | RThis -> ()

let rec validate_lo3_stmt ~(constructor : bool) (s : Ast.stmt) : unit =
  match s.desc with
  | Assign (_, value) | Return value -> validate_lo3_expr value
  | CallStmt (receiver, _, args) ->
      validate_lo3_receiver receiver;
      List.iter validate_lo3_expr args
  | ThisCtor args ->
      if not constructor then
        syntax_error ~loc:s.sloc
          "constructor delegation is only valid in a constructor";
      List.iter validate_lo3_expr args
  | If (condition, yes, no) ->
      validate_lo3_expr condition;
      validate_lo3_block ~constructor yes;
      validate_lo3_block ~constructor no
  | While (condition, body) ->
      validate_lo3_expr condition;
      validate_lo3_block ~constructor body
  | Break | Skip -> ()

and validate_lo3_block ~(constructor : bool) (block : Ast.block) : unit =
  Nonempty.iter (validate_lo3_stmt ~constructor) block.stmts

let validate_lo3_class (class_ : Ast.class_decl) : unit =
  Option.iter
    (List.iter (fun (c : Ast.constructor_decl) ->
         validate_lo3_block ~constructor:true c.body))
    class_.constructors;
  List.iter
    (fun (m : Ast.method_decl) -> validate_lo3_block ~constructor:false m.body)
    class_.methods

let parse (lx : Lexer.t) : Ast.t =
  match Lexer.peek lx with
  | Token.KW_CLASS, _ ->
      let rec loop acc =
        match Lexer.peek lx with
        | Token.EOF, _ -> List.rev acc
        | Token.KW_CLASS, _ -> loop (class_decl lx :: acc)
        | tok, loc ->
            syntax_error ~loc "expected a class declaration but found %s"
              (describe tok)
      in
      let classes = loop [] in
      List.iter validate_lo3_class classes;
      expect lx Token.EOF;
      ClassProgram classes
  | _ ->
      let rec loop acc =
        match Lexer.peek lx with
        | Token.EOF, _ -> List.rev acc
        | _ -> loop (method_decl lx :: acc)
      in
      let methods = loop [] in
      expect lx Token.EOF;
      Program methods

let pass : (Lexer.t, Ast.t) Pass.t =
  Pass.make ~name:"parse" ~sentinel:Error_code.E_PARSE_PHASE_OTHER
    ~pp:Ast_printer.dump parse
