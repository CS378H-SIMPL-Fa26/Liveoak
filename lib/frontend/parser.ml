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
            | LPAREN -> "("
            | RPAREN -> ")"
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
      | Token.LPAREN, _ ->
          skip lx;
          let args = actuals lx in
          expect lx Token.RPAREN;
          mk_expr ~loc (Call (x, args))
      | _ -> mk_expr ~loc (Var x))
  | Token.LPAREN, lparen_loc ->
      skip lx;
      paren_expr lx lparen_loc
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

let var_decl (lx : Lexer.t) : Ast.var_decl =
  let tok, loc = Lexer.next lx in
  let ty =
    match ty_of_token tok with
    | Some ty -> ty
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

let var_decls (lx : Lexer.t) : Ast.var_decl list =
  let rec loop acc =
    match Lexer.peek lx with
    | tok, _ when Option.is_some (ty_of_token tok) -> loop (var_decl lx :: acc)
    | _ -> List.rev acc
  in
  loop []

let rec stmt (lx : Lexer.t) : Ast.stmt =
  match Lexer.peek lx with
  | Token.SEMI, loc ->
      skip lx;
      mk_stmt ~loc Skip
  | Token.KW_IF, loc ->
      skip lx;
      expect lx Token.LPAREN;
      let cond = expr lx in
      expect lx Token.RPAREN;
      let then_ = block lx in
      expect lx Token.KW_ELSE;
      let else_ = block lx in
      mk_stmt ~loc (If (cond, then_, else_))
  | Token.KW_WHILE, loc ->
      skip lx;
      expect lx Token.LPAREN;
      let cond = expr lx in
      expect lx Token.RPAREN;
      let body = block lx in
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
  | Token.IDENT _, loc ->
      let x, _ = ident lx in
      expect lx Token.EQ;
      let e = expr lx in
      expect lx Token.SEMI;
      mk_stmt ~loc (Assign (x, e))
  | t, loc -> syntax_error ~loc "expected a statement but found %s" (describe t)

and block (lx : Lexer.t) : Ast.block =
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

let formals (lx : Lexer.t) : Ast.formal list =
  let formal () : Ast.formal =
    let tok, loc = Lexer.next lx in
    let fty =
      match ty_of_token tok with
      | Some ty -> ty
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

let method_decl (lx : Lexer.t) : Ast.method_decl =
  let tok, loc = Lexer.next lx in
  let ret =
    match ty_of_token tok with
    | Some ty -> ty
    | None ->
        syntax_error ~loc "expected a method declaration but found %s"
          (describe tok)
  in
  let mname, _ = ident lx in
  expect lx Token.LPAREN;
  let formals = formals lx in
  expect lx Token.RPAREN;
  let body = block lx in
  { Ast.ret; mname; formals; body; mloc = loc }

let parse (lx : Lexer.t) : Ast.t =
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
