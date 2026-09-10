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
  | KW_VOID -> Some TVoid
  | IDENT name -> Some (TClass name)
  | _ -> None

let parse_ty (lx : Lexer.t) : Ast.ty * Loc.t =
  let tok, loc = Lexer.next lx in
  match ty_of_token tok with
  | Some ty -> (ty, loc)
  | None -> syntax_error ~loc "expected a type but found %s" (describe tok)

let starts_decl (lx : Lexer.t) : bool =
  match Lexer.peek lx with
  | (Token.KW_INT | KW_BOOL | KW_STRING | KW_VOID), _ -> true
  | Token.IDENT _, _ -> (
      match Lexer.peek2 lx with Token.IDENT _, _ -> true | _ -> false)
  | _ -> false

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
      | Token.DOT, _ -> method_call lx (mk_expr ~loc (Var x))
      | Token.LPAREN, _ ->
          skip lx;
          let args = actuals lx in
          expect lx Token.RPAREN;
          mk_expr ~loc (Call (x, args))
      | _ -> mk_expr ~loc (Var x))
  | Token.KW_THIS, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.DOT, _ -> method_call lx (mk_expr ~loc This)
      | _ -> mk_expr ~loc This)
  | Token.KW_NULL, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.DOT, _ -> method_call lx (mk_expr ~loc Null)
      | _ -> mk_expr ~loc Null)
  | Token.KW_NEW, loc ->
      skip lx;
      let name, _ = ident lx in
      expect lx Token.LPAREN;
      let args = actuals lx in
      expect lx Token.RPAREN;
      mk_expr ~loc (New (name, args))
  | Token.LPAREN, lparen_loc -> (
      skip lx;
      let inner = paren_expr lx lparen_loc in
      match Lexer.peek lx with
      | Token.DOT, _ -> method_call lx inner
      | _ -> inner)
  | t, loc ->
      syntax_error ~loc "expected an expression but found %s" (describe t)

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

and call_tail (lx : Lexer.t) : string * Ast.expr list =
  expect lx Token.DOT;
  let name, _ = ident lx in
  expect lx Token.LPAREN;
  let args = actuals lx in
  expect lx Token.RPAREN;
  (name, args)

and method_call (lx : Lexer.t) (receiver : Ast.expr) : Ast.expr =
  let name, args = call_tail lx in
  mk_expr ~loc:receiver.eloc (MethodCall (receiver, name, args))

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

let reject_keyword_as_type (lx : Lexer.t) : unit =
  match (Lexer.peek lx, Lexer.peek2 lx) with
  | (tok, loc), (Token.IDENT _, _)
    when tok <> Token.KW_RETURN && Option.is_none (ty_of_token tok) -> (
      match keyword_text tok with
      | Some kw ->
          Diag.errorf ~code:Error_code.E_RESERVED_KEYWORD_AS_IDENTIFIER ~loc
            "reserved keyword '%s' cannot be used as a type name" kw
      | None -> ())
  | _ -> ()

let var_decl (lx : Lexer.t) : Ast.var_decl =
  let ty, loc = parse_ty lx in
  let first = ident lx in
  let rec more acc =
    match Lexer.peek lx with
    | Token.COMMA, _ -> (
        skip lx;
        match Lexer.peek lx with
        | ((Token.KW_INT | KW_BOOL | KW_STRING | KW_VOID) as tok), loc ->
            syntax_error ~loc "expected an identifier but found %s"
              (describe tok)
        | _ -> more (ident lx :: acc))
    | _ -> List.rev acc
  in
  let rest = more [] in
  expect lx Token.SEMI;
  mk_var_decl ~ty ~names:Nonempty.(first :: rest) ~loc

let var_decls (lx : Lexer.t) : Ast.var_decl list =
  let rec loop acc =
    reject_keyword_as_type lx;
    if starts_decl lx then loop (var_decl lx :: acc) else List.rev acc
  in
  loop []

let rec stmt (lx : Lexer.t) : Ast.stmt =
  reject_keyword_as_type lx;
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
  | Token.IDENT x, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.EQ, _ ->
          skip lx;
          let e = expr lx in
          expect lx Token.SEMI;
          mk_stmt ~loc (Assign (x, e))
      | Token.DOT, _ -> call_stmt lx (mk_expr ~loc (Var x))
      | tok, found ->
          syntax_error ~loc:found "expected '=' or '.' but found %s"
            (describe tok))
  | Token.KW_THIS, loc -> (
      skip lx;
      match Lexer.peek lx with
      | Token.LPAREN, _ ->
          Diag.errorf ~code:Error_code.E_DELEGATION_NOT_FIRST_STATEMENT ~loc
            "a this(...) delegation may only be the first statement of a \
             constructor"
      | Token.DOT, _ -> call_stmt lx (mk_expr ~loc This)
      | tok, found ->
          syntax_error ~loc:found "expected '(' or '.' but found %s"
            (describe tok))
  | Token.LPAREN, loc ->
      (* A parenthesized expression can only start a call statement. *)
      skip lx;
      call_stmt lx (paren_expr lx loc)
  | t, loc -> syntax_error ~loc "expected a statement but found %s" (describe t)

and call_stmt (lx : Lexer.t) (receiver : Ast.expr) : Ast.stmt =
  let name, args = call_tail lx in
  expect lx Token.SEMI;
  mk_stmt ~loc:receiver.eloc (CallStmt (receiver, name, args))

(* Statements up to, but not including, the closing brace. *)
and stmts (lx : Lexer.t) : Ast.stmt list =
  let rec loop acc =
    match Lexer.peek lx with
    | Token.RBRACE, _ -> List.rev acc
    | _ -> loop (stmt lx :: acc)
  in
  loop []

and block (lx : Lexer.t) : Ast.block =
  expect lx Token.LBRACE;
  let bdecls = var_decls lx in
  let body = stmts lx in
  let _, close_loc = Lexer.next lx in
  match body with
  | [] ->
      syntax_error ~loc:close_loc "a block must contain at least one statement"
  | first :: rest -> { bdecls; stmts = Nonempty.(first :: rest) }

let formals (lx : Lexer.t) : Ast.formal list =
  let formal () : Ast.formal =
    let fty, _ = parse_ty lx in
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
  (match Lexer.peek lx with
  | tok, loc when Option.is_none (ty_of_token tok) ->
      syntax_error ~loc "expected a method declaration but found %s"
        (describe tok)
  | _ -> ());
  let ret, loc = parse_ty lx in
  let mname, _ = ident lx in
  expect lx Token.LPAREN;
  let formals = formals lx in
  expect lx Token.RPAREN;
  let body = block lx in
  { Ast.ret; mname; formals; body; mloc = loc }

let constructor_decl (lx : Lexer.t) ~(class_name : string) :
    Ast.constructor_decl =
  let ctor_name, ctor_loc = ident lx in
  if ctor_name <> class_name then
    Diag.errorf ~code:Error_code.E_MALFORMED_CONSTRUCTOR ~loc:ctor_loc
      "constructor '%s' must be named after its class '%s'" ctor_name class_name;
  expect lx Token.LPAREN;
  let ctor_formals = formals lx in
  expect lx Token.RPAREN;
  expect lx Token.LBRACE;
  let ctor_delegate =
    match (Lexer.peek lx, Lexer.peek2 lx) with
    | (Token.KW_THIS, _), (Token.LPAREN, _) ->
        skip lx;
        skip lx;
        let args = actuals lx in
        expect lx Token.RPAREN;
        expect lx Token.SEMI;
        Some args
    | _ -> None
  in
  let ctor_decls = var_decls lx in
  let ctor_stmts = stmts lx in
  expect lx Token.RBRACE;
  {
    Ast.ctor_name;
    ctor_formals;
    ctor_delegate;
    ctor_decls;
    ctor_stmts;
    ctor_loc;
  }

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

let class_decl (lx : Lexer.t) : Ast.class_decl =
  let _, class_loc = Lexer.next lx in
  let class_name, _ = ident lx in
  expect_section lx ~class_name Token.LPAREN ~section:"field";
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
              class_name
        | _ -> ());
        let first = constructor_decl lx ~class_name in
        let rec more acc =
          match Lexer.peek lx with
          | Token.RBRACKET, _ -> List.rev acc
          | _ -> more (constructor_decl lx ~class_name :: acc)
        in
        let rest = more [] in
        expect lx Token.RBRACKET;
        Some Nonempty.(first :: rest)
    | _ -> None
  in
  expect_section lx ~class_name Token.LBRACE ~section:"method";
  let rec methods acc =
    match Lexer.peek lx with
    | Token.RBRACE, _ -> List.rev acc
    | _ -> methods (method_decl lx :: acc)
  in
  let methods = methods [] in
  expect lx Token.RBRACE;
  { Ast.class_name; fields; constructors; methods; class_loc }

let rec reject_lo2_calls_expr (e : Ast.expr) : unit =
  let all = List.iter reject_lo2_calls_expr in
  match e.desc with
  | Call _ ->
      syntax_error ~loc:e.eloc "LO-3 method calls require an object receiver"
  | New (_, args) -> all args
  | MethodCall (receiver, _, args) -> all (receiver :: args)
  | Unary (_, operand) -> reject_lo2_calls_expr operand
  | Binary (_, left, right) -> all [ left; right ]
  | Cond (condition, yes, no) -> all [ condition; yes; no ]
  | Lit _ | Var _ | This | Null -> ()

let rec reject_lo2_calls_stmt (s : Ast.stmt) : unit =
  match s.desc with
  | Assign (_, value) | Return value -> reject_lo2_calls_expr value
  | CallStmt (receiver, _, args) ->
      List.iter reject_lo2_calls_expr (receiver :: args)
  | If (condition, yes, no) ->
      reject_lo2_calls_expr condition;
      reject_lo2_calls_block yes;
      reject_lo2_calls_block no
  | While (condition, body) ->
      reject_lo2_calls_expr condition;
      reject_lo2_calls_block body
  | Break | Skip -> ()

and reject_lo2_calls_block (block : Ast.block) : unit =
  Nonempty.iter reject_lo2_calls_stmt block.stmts

let reject_lo2_calls_class (class_ : Ast.class_decl) : unit =
  Option.iter
    (Nonempty.iter (fun (c : Ast.constructor_decl) ->
         Option.iter (List.iter reject_lo2_calls_expr) c.ctor_delegate;
         List.iter reject_lo2_calls_stmt c.ctor_stmts))
    class_.constructors;
  List.iter
    (fun (m : Ast.method_decl) -> reject_lo2_calls_block m.body)
    class_.methods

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
  List.iter reject_lo2_calls_class classes;
  expect lx Token.EOF;
  ClassProgram classes

let parse_methods (lx : Lexer.t) : Ast.t =
  let rec loop acc =
    match Lexer.peek lx with
    | Token.EOF, _ -> List.rev acc
    | _ -> loop (method_decl lx :: acc)
  in
  let methods = loop [] in
  expect lx Token.EOF;
  Program methods

let pass (entry : Lexer.t -> Ast.t) : (Lexer.t, Ast.t) Pass.t =
  Pass.make ~name:"parse" ~sentinel:Error_code.E_PARSE_PHASE_OTHER
    ~pp:Ast_printer.dump entry
