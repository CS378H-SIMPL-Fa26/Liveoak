open Liveoak_support

let syntax_error : loc:Loc.t -> ('a, Format.formatter, unit, 'b) format4 -> 'a =
 fun ~loc fmt -> Diag.errorf ~code:Error_code.E_PARSE_PHASE_OTHER ~loc fmt

let expect (lx : Lexer.t) (tok : Token.t) : unit =
  let t, loc = Lexer.next lx in
  if t <> tok then
    syntax_error ~loc "expected %s but found %s" (Token.describe tok)
      (Token.describe t)

let ident (lx : Lexer.t) : string * Loc.t =
  match Lexer.next lx with
  | Token.IDENT s, loc -> (s, loc)
  | t, loc -> (
      match Token.keyword_text t with
      | Some kw ->
          Diag.errorf ~code:Error_code.E_RESERVED_KEYWORD_AS_IDENTIFIER ~loc
            "reserved keyword '%s' cannot be used as an identifier" kw
      | None ->
          syntax_error ~loc "expected an identifier but found %s"
            (Token.describe t))

let ty_of_token : Token.t -> Ast.ty option = function
  | KW_INT -> Some TInt
  | KW_BOOL -> Some TBool
  | KW_STRING -> Some TString
  | _ -> None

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
      Ast.mk_expr ~loc (Lit (LInt n))
  | Token.STRING s, loc ->
      skip lx;
      Ast.mk_expr ~loc (Lit (LString s))
  | Token.TRUE, loc ->
      skip lx;
      Ast.mk_expr ~loc (Lit (LBool true))
  | Token.FALSE, loc ->
      skip lx;
      Ast.mk_expr ~loc (Lit (LBool false))
  | Token.IDENT x, loc ->
      skip lx;
      Ast.mk_expr ~loc (Var x)
  | Token.LPAREN, lparen_loc ->
      skip lx;
      paren_expr lx lparen_loc
  | t, loc ->
      syntax_error ~loc "expected an expression but found %s" (Token.describe t)

and paren_expr (lx : Lexer.t) (lparen_loc : Loc.t) : Ast.expr =
  match Lexer.peek lx with
  | Token.TILDE, _ ->
      skip lx;
      let e = expr lx in
      expect lx Token.RPAREN;
      Ast.mk_expr ~loc:lparen_loc (Unary (Neg, e))
  | Token.BANG, _ ->
      skip lx;
      let e = expr lx in
      expect lx Token.RPAREN;
      Ast.mk_expr ~loc:lparen_loc (Unary (Not, e))
  | _ -> (
      let e1 = expr lx in
      match Lexer.next lx with
      | Token.QUESTION, _ ->
          let e2 = expr lx in
          expect lx Token.COLON;
          let e3 = expr lx in
          expect lx Token.RPAREN;
          Ast.mk_expr ~loc:lparen_loc (Cond (e1, e2, e3))
      | Token.RPAREN, _ -> e1 (* grouping: no AST node *)
      | t, loc -> (
          match binop_of_token t with
          | Some op ->
              let e2 = expr lx in
              expect lx Token.RPAREN;
              Ast.mk_expr ~loc:lparen_loc (Binary (op, e1, e2))
          | None ->
              syntax_error ~loc
                "expected '?', a binary operator, or ')' but found %s"
                (Token.describe t)))

let var_decl (lx : Lexer.t) : Ast.var_decl =
  let tok, loc = Lexer.next lx in
  let ty =
    match ty_of_token tok with
    | Some ty -> ty
    | None ->
        syntax_error ~loc "expected a type but found %s" (Token.describe tok)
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
  Ast.mk_var_decl ~ty ~names:Nonempty.(first :: rest) ~loc

let var_decls (lx : Lexer.t) : Ast.var_decl list =
  let rec loop acc =
    match Lexer.peek lx with
    | tok, _ when Option.is_some (ty_of_token tok) -> loop (var_decl lx :: acc)
    | _ -> List.rev acc
  in
  loop []

let stmt (lx : Lexer.t) : Ast.stmt =
  match Lexer.peek lx with
  | Token.SEMI, loc ->
      skip lx;
      Ast.mk_stmt ~loc Skip
  | Token.IDENT _, loc ->
      let x, _ = ident lx in
      expect lx Token.EQ;
      let e = expr lx in
      expect lx Token.SEMI;
      Ast.mk_stmt ~loc (Assign (x, e))
  | t, loc ->
      syntax_error ~loc "expected a statement but found %s" (Token.describe t)

let block (lx : Lexer.t) : Ast.block =
  expect lx Token.LBRACE;
  let bdecls = var_decls lx in
  (match Lexer.peek lx with
  | Token.RBRACE, loc ->
      syntax_error ~loc "a block must contain at least one statement"
  | _ -> ());
  let first = stmt lx in
  let rec more acc =
    match Lexer.peek lx with
    | Token.RBRACE, _ -> List.rev acc
    | _ -> more (stmt lx :: acc)
  in
  let rest = more [] in
  expect lx Token.RBRACE;
  { bdecls; stmts = Nonempty.(first :: rest) }

let body (lx : Lexer.t) : Ast.body =
  let decls = var_decls lx in
  let block = block lx in
  { decls; block }

let parse (lx : Lexer.t) : Ast.t =
  let b = body lx in
  expect lx Token.EOF;
  Program b

let pass : (Lexer.t, Ast.t) Pass.t =
  Pass.make ~name:"parse" ~sentinel:Error_code.E_PARSE_PHASE_OTHER ~pp:Ast.dump
    parse
