open Liveoak_support

let syntax_error : loc:Loc.t -> ('a, Format.formatter, unit, 'b) format4 -> 'a =
 fun ~loc fmt -> Diag.errorf ~code:Error_code.E_PARSE_PHASE_OTHER ~loc fmt

let mk_expr ~(loc : Loc.t) (desc : Ast.Expr.kind) : Ast.Expr.t = { desc; loc }
let mk_stmt ~(loc : Loc.t) (desc : Ast.Stmt.kind) : Ast.Stmt.t = { desc; loc }

let mk_var_decl ~(ty : Ty.t) ~(names : (string * Loc.t) Nonempty.t)
    ~(loc : Loc.t) : Ast.Var_decl.t =
  { ty; names; loc }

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
  | KW_GEN -> Some "gen"
  | KW_YIELD -> Some "yield"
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
            | KW_INSTANCEOF | KW_VOID | KW_GEN | KW_YIELD ->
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

let skip (lx : Lexer.t) : unit = ignore (Lexer.next lx : Token.t * Loc.t)

let ty_of_token : Token.t -> Ty.t option = function
  | KW_INT -> Some Ty.Int
  | KW_BOOL -> Some Ty.Bool
  | KW_STRING -> Some Ty.String
  | KW_VOID -> Some Ty.Void
  | IDENT name -> Some (Ty.Class name)
  | _ -> None

(* Whether a type begins with [tok]: a one-token type, or [gen]. *)
let starts_ty (tok : Token.t) : bool =
  tok = Token.KW_GEN || Option.is_some (ty_of_token tok)

(* Type -> gen ( '(' Type ')' )? Type, or a one-token type. No type starts
   with '(', so one token after [gen] tells an input type from the output. *)
let rec parse_ty (lx : Lexer.t) : Ty.t * Loc.t =
  let tok, loc = Lexer.next lx in
  match tok with
  | Token.KW_GEN ->
      let input =
        match Lexer.peek lx with
        | Token.LPAREN, _ ->
            skip lx;
            let input, _ = parse_ty lx in
            expect lx Token.RPAREN;
            Some input
        | _ -> None
      in
      let output, _ = parse_ty lx in
      (Ty.Gen { input; output }, loc)
  | _ -> (
      match ty_of_token tok with
      | Some ty -> (ty, loc)
      | None -> syntax_error ~loc "expected a type but found %s" (describe tok))

let starts_decl (lx : Lexer.t) : bool =
  match Lexer.peek lx with
  | (Token.KW_INT | KW_BOOL | KW_STRING | KW_VOID | KW_GEN), _ -> true
  | Token.IDENT _, _ -> (
      match Lexer.peek2 lx with Token.IDENT _, _ -> true | _ -> false)
  | _ -> false

let binop_of_token : Token.t -> Ast.Expr.binop option = function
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

let starts_expr : Token.t -> bool = function
  | INT _ | STRING _ | TRUE | FALSE | IDENT _ | KW_THIS | KW_NULL | KW_NEW
  | KW_SUPER | LPAREN ->
      true
  | _ -> false

let rec expr (lx : Lexer.t) : Ast.Expr.t =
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
      | Token.DOT, _ -> method_call lx (mk_expr ~loc (Var x))
      | Token.LPAREN, _ ->
          syntax_error ~loc "LO-3 method calls require an object receiver"
      | _ -> mk_expr ~loc (Var x))
  | Token.KW_THIS, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.DOT, _ -> method_call lx (mk_expr ~loc This)
      | _ -> mk_expr ~loc This)
  | Token.KW_NULL, loc ->
      skip lx;
      mk_expr ~loc Null
  | Token.KW_SUPER, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.DOT, _ ->
          let name, args = call_tail lx in
          mk_expr ~loc (SuperCall (name, args))
      | tok, found ->
          syntax_error ~loc:found "expected '.' after 'super' but found %s"
            (describe tok))
  | Token.KW_NEW, loc ->
      skip lx;
      let name, _ = ident lx in
      expect lx Token.LPAREN;
      let args = actuals lx in
      expect lx Token.RPAREN;
      mk_expr ~loc (New (name, args))
  | Token.LPAREN, lparen_loc ->
      skip lx;
      call_suffix lx (paren_expr lx lparen_loc)
  | t, loc ->
      syntax_error ~loc "expected an expression but found %s" (describe t)

and actuals (lx : Lexer.t) : Ast.Expr.t list =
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

and call_tail (lx : Lexer.t) : string * Ast.Expr.t list =
  expect lx Token.DOT;
  let name, _ = ident lx in
  expect lx Token.LPAREN;
  let args = actuals lx in
  expect lx Token.RPAREN;
  (name, args)

and method_call (lx : Lexer.t) (receiver : Ast.Expr.t) : Ast.Expr.t =
  let name, args = call_tail lx in
  mk_expr ~loc:receiver.loc (MethodCall (receiver, name, args))

(* An optional method call on a parenthesized receiver. *)
and call_suffix (lx : Lexer.t) (receiver : Ast.Expr.t) : Ast.Expr.t =
  match Lexer.peek lx with
  | Token.DOT, _ -> method_call lx receiver
  | _ -> receiver

(* A cast, ((T) e), shares its first tokens with a grouped operand, ((e) ...).
   After the inner '(' a type keyword settles it at once; a lone identifier is
   a type exactly when an expression follows its ')'. Consuming that common
   prefix first keeps the decision within the grammar's two-token lookahead. *)
and paren_expr (lx : Lexer.t) (lparen_loc : Loc.t) : Ast.Expr.t =
  match Lexer.peek lx with
  | Token.LPAREN, inner_loc -> (
      skip lx;
      match (Lexer.peek lx, Lexer.peek2 lx) with
      | ((Token.KW_INT | KW_BOOL | KW_STRING | KW_VOID | KW_GEN), _), _ ->
          let ty, _ = parse_ty lx in
          expect lx Token.RPAREN;
          cast lx lparen_loc ty
      | (Token.IDENT name, loc), (Token.RPAREN, _) ->
          skip lx;
          skip lx;
          if starts_expr (fst (Lexer.peek lx)) then
            cast lx lparen_loc (Ty.Class name)
          else
            paren_tail lx lparen_loc (call_suffix lx (mk_expr ~loc (Var name)))
      | _ -> paren_tail lx lparen_loc (call_suffix lx (paren_expr lx inner_loc))
      )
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
  | _ -> paren_tail lx lparen_loc (expr lx)

(* After '( ( Type )': the operand and the closing paren. *)
and cast (lx : Lexer.t) (lparen_loc : Loc.t) (ty : Ty.t) : Ast.Expr.t =
  let e = expr lx in
  expect lx Token.RPAREN;
  mk_expr ~loc:lparen_loc (Cast (ty, e))

(* The rest of a parenthesized expression once its first operand is parsed. *)
and paren_tail (lx : Lexer.t) (lparen_loc : Loc.t) (e1 : Ast.Expr.t) :
    Ast.Expr.t =
  match Lexer.next lx with
  | Token.QUESTION, _ ->
      let e2 = expr lx in
      expect lx Token.COLON;
      let e3 = expr lx in
      expect lx Token.RPAREN;
      mk_expr ~loc:lparen_loc (Cond (e1, e2, e3))
  | Token.RPAREN, _ -> e1 (* grouping: no AST node *)
  | Token.KW_INSTANCEOF, _ ->
      let name, _ = ident lx in
      expect lx Token.RPAREN;
      mk_expr ~loc:lparen_loc (InstanceOf (e1, name))
  | t, loc -> (
      match binop_of_token t with
      | Some op ->
          let e2 = expr lx in
          expect lx Token.RPAREN;
          mk_expr ~loc:lparen_loc (Binary (op, e1, e2))
      | None ->
          syntax_error ~loc
            "expected '?', 'instanceof', a binary operator, or ')' but found %s"
            (describe t))

let var_decl (lx : Lexer.t) : Ast.Var_decl.t =
  let ty, loc = parse_ty lx in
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

let var_decls (lx : Lexer.t) : Ast.Var_decl.t list =
  let rec loop acc =
    if starts_decl lx then loop (var_decl lx :: acc) else List.rev acc
  in
  loop []

let not_first_delegation ~(loc : Loc.t) (kw : Token.t) : 'a =
  Diag.errorf ~code:Error_code.E_DELEGATION_NOT_FIRST_STATEMENT ~loc
    "a %s(...) delegation may only be the first statement of a constructor"
    (Option.get (keyword_text kw))

let rec stmt (lx : Lexer.t) : Ast.Stmt.t =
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
  | Token.KW_YIELD, loc ->
      skip lx;
      let e = expr lx in
      expect lx Token.SEMI;
      mk_stmt ~loc (Yield e)
  | Token.IDENT x, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.EQ, _ ->
          skip lx;
          let receive =
            match Lexer.peek lx with
            | Token.KW_YIELD, _ ->
                skip lx;
                true
            | _ -> false
          in
          let e = expr lx in
          expect lx Token.SEMI;
          mk_stmt ~loc (if receive then Receive (x, e) else Assign (x, e))
      | Token.DOT, _ -> call_stmt lx (mk_expr ~loc (Var x))
      | tok, found ->
          syntax_error ~loc:found "expected '=' or '.' but found %s"
            (describe tok))
  | Token.KW_THIS, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.LPAREN, _ -> not_first_delegation ~loc Token.KW_THIS
      | Token.DOT, _ -> call_stmt lx (mk_expr ~loc This)
      | tok, found ->
          syntax_error ~loc:found "expected '(' or '.' but found %s"
            (describe tok))
  | Token.KW_SUPER, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.LPAREN, _ -> not_first_delegation ~loc Token.KW_SUPER
      | Token.DOT, _ ->
          let name, args = call_tail lx in
          expect lx Token.SEMI;
          mk_stmt ~loc (SuperCallStmt (name, args))
      | tok, found ->
          syntax_error ~loc:found "expected '(' or '.' but found %s"
            (describe tok))
  | Token.LPAREN, loc ->
      (* A parenthesized expression can only start a call statement. *)
      skip lx;
      call_stmt lx (paren_expr lx loc)
  | t, loc -> syntax_error ~loc "expected a statement but found %s" (describe t)

and call_stmt (lx : Lexer.t) (receiver : Ast.Expr.t) : Ast.Stmt.t =
  let name, args = call_tail lx in
  expect lx Token.SEMI;
  mk_stmt ~loc:receiver.loc (CallStmt (receiver, name, args))

(* Statements up to, but not including, the closing brace. *)
and stmts (lx : Lexer.t) : Ast.Stmt.t list =
  let rec loop acc =
    match Lexer.peek lx with
    | Token.RBRACE, _ -> List.rev acc
    | _ -> loop (stmt lx :: acc)
  in
  loop []

and block (lx : Lexer.t) : Ast.Stmt.block =
  expect lx Token.LBRACE;
  let decls = var_decls lx in
  let body = stmts lx in
  let _, close_loc = Lexer.next lx in
  match body with
  | [] ->
      syntax_error ~loc:close_loc "a block must contain at least one statement"
  | first :: rest -> { decls; stmts = Nonempty.(first :: rest) }

let formals (lx : Lexer.t) : Ast.Formal.t list =
  let formal () : Ast.Formal.t =
    let ty, _ = parse_ty lx in
    let name, loc = ident lx in
    { ty; name; loc }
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

let method_decl (lx : Lexer.t) : Ast.Method.t =
  (match Lexer.peek lx with
  | tok, loc when not (starts_ty tok) ->
      syntax_error ~loc "expected a method declaration but found %s"
        (describe tok)
  | _ -> ());
  let ret, loc = parse_ty lx in
  let name, _ = ident lx in
  expect lx Token.LPAREN;
  let formals = formals lx in
  expect lx Token.RPAREN;
  let body = block lx in
  { ret; name; formals; body; loc }

let constructor_decl (lx : Lexer.t) ~(class_name : string) : Ast.Constructor.t =
  let name, loc = ident lx in
  if name <> class_name then
    Diag.errorf ~code:Error_code.E_MALFORMED_CONSTRUCTOR ~loc
      "constructor '%s' must be named after its class '%s'" name class_name;
  expect lx Token.LPAREN;
  let formals = formals lx in
  expect lx Token.RPAREN;
  expect lx Token.LBRACE;
  let delegate =
    match (Lexer.peek lx, Lexer.peek2 lx) with
    | (((Token.KW_THIS | KW_SUPER) as kw), _), (Token.LPAREN, _) ->
        skip lx;
        skip lx;
        let args = actuals lx in
        expect lx Token.RPAREN;
        expect lx Token.SEMI;
        Some
          (if kw = Token.KW_THIS then Ast.Constructor.This args else Super args)
    | _ -> None
  in
  let decls = var_decls lx in
  (* A statement-level delegation is the grammar's one rejected prefix: name
     the mixed-kind case, and let [stmt] classify the rest. *)
  let rec body acc =
    match (Lexer.peek lx, Lexer.peek2 lx) with
    | (Token.RBRACE, _), _ -> List.rev acc
    | (((Token.KW_THIS | KW_SUPER) as kw), loc), (Token.LPAREN, _) -> (
        match (delegate, kw) with
        | Some (This _), Token.KW_SUPER | Some (Super _), Token.KW_THIS ->
            Diag.errorf ~code:Error_code.E_DELEGATION_BOTH_SUPER_AND_THIS ~loc
              "constructor '%s' delegates with both super(...) and this(...)"
              name
        | _ -> not_first_delegation ~loc kw)
    | _ -> body (stmt lx :: acc)
  in
  let stmts = body [] in
  expect lx Token.RBRACE;
  { name; formals; delegate; decls; stmts; loc }

let malformed_class :
    loc:Loc.t -> ('a, Format.formatter, unit, 'b) format4 -> 'a =
 fun ~loc fmt -> Diag.errorf ~code:Error_code.E_MALFORMED_CLASS_DECL ~loc fmt

let expect_section (lx : Lexer.t) ~(class_name : string) (open_ : Token.t)
    ~(section : string) : unit =
  match Lexer.peek lx with
  | tok, _ when tok = open_ -> skip lx
  | tok, loc ->
      malformed_class ~loc
        "class '%s' must open its %s section with %s but found %s" class_name
        section (describe open_) (describe tok)

let class_decl (lx : Lexer.t) : Ast.Class.t =
  let _, loc = Lexer.next lx in
  let name, _ = ident lx in
  let parent =
    match Lexer.peek lx with
    | Token.KW_EXTENDS, _ ->
        skip lx;
        Some (fst (ident lx))
    | _ -> None
  in
  expect_section lx ~class_name:name Token.LPAREN ~section:"field";
  let fields = var_decls lx in
  expect lx Token.RPAREN;
  let constructors =
    match Lexer.peek lx with
    | Token.LBRACKET, _ ->
        skip lx;
        (match Lexer.peek lx with
        | Token.RBRACKET, loc ->
            malformed_class ~loc
              "the constructor section of class '%s' must declare at least one \
               constructor"
              name
        | _ -> ());
        let first = constructor_decl lx ~class_name:name in
        let rec more acc =
          match Lexer.peek lx with
          | Token.RBRACKET, _ -> List.rev acc
          | _ -> more (constructor_decl lx ~class_name:name :: acc)
        in
        let rest = more [] in
        expect lx Token.RBRACKET;
        Some Nonempty.(first :: rest)
    | _ -> None
  in
  expect_section lx ~class_name:name Token.LBRACE ~section:"method";
  let rec methods acc =
    match Lexer.peek lx with
    | Token.RBRACE, _ -> List.rev acc
    | _ -> methods (method_decl lx :: acc)
  in
  let methods = methods [] in
  expect lx Token.RBRACE;
  { name; parent; fields; constructors; methods; loc }

let parse_classes (lx : Lexer.t) : Ast.t =
  let rec loop acc =
    match Lexer.peek lx with
    | Token.EOF, _ -> List.rev acc
    | Token.KW_CLASS, _ -> loop (class_decl lx :: acc)
    | ((Token.LPAREN | LBRACKET | LBRACE) as tok), loc ->
        malformed_class ~loc
          "unexpected %s: class sections must appear in the order ( fields ) [ \
           constructors ] { methods }"
          (describe tok)
    | tok, loc ->
        syntax_error ~loc "expected a class declaration but found %s"
          (describe tok)
  in
  let classes = loop [] in
  expect lx Token.EOF;
  ClassProgram classes

let pass : (Lexer.t, Ast.t) Pass.t =
  Pass.make ~name:"parse" ~sentinel:Error_code.E_PARSE_PHASE_OTHER
    ~pp:Ast_printer.dump parse_classes
