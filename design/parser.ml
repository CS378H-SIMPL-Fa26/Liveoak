(** Parser combinators over the token list, and the grammar written with them.
    Alternatives commit once they consume a token (Parsec's rule). *)

open Ast

(* ---- The parser monad -------------------------------------------------- *)

module State = struct
  type t = { rest : (Token.t * int) Nonempty_list.t; offset : int }
  (** The tokens not yet consumed, always ending in [EOF], and how many tokens
      have been consumed so far, which is how far a failure got. *)
end

type failure = { at : int; error : Lo_error.t }
(** A failure records where it happened so [choice] can prefer the deepest one
    and [many] can tell "did not start" from "started and broke". *)

module T = struct
  type 'a t = State.t -> ('a * State.t, failure) result

  let return (x : 'a) : 'a t = fun s -> Ok (x, s)

  let bind (m : 'a t) ~(f : 'a -> 'b t) : 'b t =
   fun s -> match m s with Ok (x, s') -> f x s' | Error e -> Error e

  let map = `Define_using_bind
end

include T
include Base.Monad.Make (T)
open Let_syntax

(** [both p q] runs [p] then [q] and pairs the results; Base keeps it inside
    [Let_syntax] for the applicative [and], but it reads well on its own. *)
let both = Let_syntax.both

(* ---- Primitives: the only functions that look at the token stream ------ *)

(** The current token and its line, without consuming it. *)
let peek : (Token.t * int) t = fun s -> Ok (Nonempty_list.hd s.rest, s)

(** Consume the current token. [EOF] is never consumed, so it is returned
    forever past the end of input. *)
let next : (Token.t * int) t =
 fun s ->
  let Nonempty_list.(tok :: after) = s.rest in
  match after with
  | [] -> Ok (tok, s)
  | second :: more ->
      Ok
        (tok, { rest = Nonempty_list.create second more; offset = s.offset + 1 })

(** Consume the current token and discard it. *)
let skip : unit t = ignore_m next

(** Fail at the current token. *)
let fail (kind : Lo_error.kind) : 'a t =
 fun s ->
  let _, line = Nonempty_list.hd s.rest in
  Error { at = s.offset; error = { line; kind } }

(** Consume exactly [expected]. *)
let token (expected : Token.t) : unit t =
  let%bind found, _ = peek in
  if Token.equal found expected then skip
  else fail (Expected { expected = Token.describe expected; found })

(* ---- Combinators, one per notation in the grammar -------------------- *)

(** [A B], keeping [B]. *)
let ( *> ) (p : unit t) (q : 'a t) : 'a t =
  let%bind () = p in
  q

(** [A B], keeping [A]. *)
let ( <* ) (p : 'a t) (q : unit t) : 'a t =
  let%bind x = p in
  let%map () = q in
  x

(** [A | B]: try [B] only if [A] failed without consuming; the last
    alternative's failure is the one reported. *)
let ( <|> ) (p : 'a t) (q : 'a t) : 'a t =
 fun s ->
  match p s with
  | Ok _ as ok -> ok
  | Error e1 when e1.at > s.offset -> Error e1
  | Error _ -> q s

(** [A | B | C ...]. *)
let choice (ps : 'a t list) : 'a t =
  match ps with
  | [] -> invalid_arg "choice: no alternatives"
  | p :: ps -> List.fold_left ( <|> ) p ps

(** Did [p] fail before consuming anything? Then the caller may treat that as
    "absent" rather than as a syntax error. *)
let attempt (p : 'a t) : 'a option t =
 fun s ->
  match p s with
  | Ok (x, s') -> Ok (Some x, s')
  | Error e when e.at = s.offset -> Ok (None, s)
  | Error e -> Error e

(** [A?] *)
let option (p : 'a t) : 'a option t = attempt p

(** [A*] *)
let many (p : 'a t) : 'a list t =
  let rec loop acc =
    match%bind attempt p with
    | Some x -> loop (x :: acc)
    | None -> return (List.rev acc)
  in
  loop []

(** [A+] *)
let many1 (p : 'a t) : 'a Nonempty_list.t t =
  let%bind first = p in
  let%map rest = many p in
  Nonempty_list.create first rest

(** [A ( sep A )*] *)
let sep_by1 ~(sep : unit t) (p : 'a t) : 'a Nonempty_list.t t =
  let%bind first = p in
  let%map rest = many (sep *> p) in
  Nonempty_list.create first rest

(* ---- Small helpers built on the primitives ----------------------------- *)

(** Fail at the current token with "expected ... but found ...". *)
let fail_expecting (expected : string) : 'a t =
  let%bind found, _ = peek in
  fail (Expected { expected; found })

(** A single-token production: the token that is there selects the value. *)
let one_of (what : string) (table : (Token.t * 'a) list) : 'a t =
  let%bind found, _ = peek in
  match List.find_opt (fun (t, _) -> Token.equal t found) table with
  | Some (_, x) -> skip *> return x
  | None -> fail_expecting what

(* ---- The grammar ------------------------------------------------------- *)

(** One parser per nonterminal; taking [s] explicitly keeps recursion lazy. A
    production is its right-hand side, then [>>|] and the constructor. *)
let rec parse : type k. k Nonterminal.t -> k node t =
 fun nt s ->
  let p : k node t =
    match nt with
    | Nonterminal.Program ->
        (* P2   Program -> MethodDecl* *)
        many (parse Nonterminal.MethodDecl) <* token EOF >>| fun ms ->
        Program ms
    | Nonterminal.MethodDecl ->
        (* P7   MethodDecl -> Type MethodName ( Formals? ) { VarDecl* Stmt+ }
           The body is P12's right-hand side, so a Block is read. *)
        let%bind lo_type = parse Nonterminal.Type in
        let%bind method_name = parse Nonterminal.MethodName in
        let%bind formals =
          token LPAREN *> option (parse Nonterminal.Formals) <* token RPAREN
        in
        parse Nonterminal.Block >>| fun (Block (var_decls, stmts)) ->
        MethodDecl { lo_type; method_name; formals; var_decls; stmts }
    | Nonterminal.Formals ->
        (* P9   Formals -> Type Identifier ( , Type Identifier )* *)
        let formal =
          both (parse Nonterminal.Type) (parse Nonterminal.Identifier)
        in
        sep_by1 ~sep:(token COMMA) formal >>| fun pairs -> Formals pairs
    | Nonterminal.Actuals ->
        (* P10  Actuals -> Expr ( , Expr )* *)
        sep_by1 ~sep:(token COMMA) (parse Nonterminal.Expr) >>| fun es ->
        Actuals es
    | Nonterminal.VarDecl ->
        (* P11  VarDecl -> Type Identifier ( , Identifier )* ; *)
        let names = sep_by1 ~sep:(token COMMA) (parse Nonterminal.Identifier) in
        both (parse Nonterminal.Type) names <* token SEMI >>| fun (t, ids) ->
        VarDecl (t, ids)
    | Nonterminal.Block ->
        (* P12  Block -> { VarDecl* Stmt+ } *)
        let body =
          both
            (many (parse Nonterminal.VarDecl))
            (many (parse Nonterminal.Stmt))
          >>= function
          | _, [] -> fail Empty_block
          | var_decls, first :: rest ->
              return (Block (var_decls, Nonempty_list.create first rest))
        in
        token LBRACE *> body <* token RBRACE
    | Nonterminal.Stmt ->
        let parenthesized_condition =
          token LPAREN *> parse Nonterminal.Expr <* token RPAREN
        in
        choice
          [
            (* P13  Stmt -> return Expr ; *)
            ( token KW_RETURN *> parse Nonterminal.Expr <* token SEMI
            >>| fun e -> Return e );
            (* P14  Stmt -> if ( Expr ) Block else Block *)
            ( both
                (token KW_IF *> parenthesized_condition)
                (both (parse Nonterminal.Block)
                   (token KW_ELSE *> parse Nonterminal.Block))
            >>| fun (condition, (then_block, else_block)) ->
              If { condition; then_block; else_block } );
            (* P15  Stmt -> while ( Expr ) Block *)
            ( both
                (token KW_WHILE *> parenthesized_condition)
                (parse Nonterminal.Block)
            >>| fun (condition, block) -> While (condition, block) );
            (* P16  Stmt -> break ; *)
            token KW_BREAK *> token SEMI *> return Break;
            (* P17  Stmt -> Var = Expr ; *)
            ( both
                (parse Nonterminal.Var <* token EQ)
                (parse Nonterminal.Expr <* token SEMI)
            >>| fun (var, expr) -> Assign (var, expr) );
            (* P18  Stmt -> ; *)
            token SEMI *> return EmptyStmt;
            fail_expecting "a statement";
          ]
    | Nonterminal.Expr ->
        (* Shared prefixes (Identifier for P24/P31, [(] for P25-P28) are read
           once; a named continuation chooses the tail. *)
        (* after Identifier: P24 continues with ( Actuals? ), P31 is done *)
        let call_or_var id =
          choice
            [
              ( token LPAREN *> option (parse Nonterminal.Actuals)
              <* token RPAREN
              >>| fun actuals -> MethodCall (MethodName id, actuals) );
              return (VarExpr (Var id));
            ]
        in
        (* after ( Expr : P25, P26 and P28 differ in what follows *)
        let after_left left =
          choice
            [
              (* P25  Expr -> ( Expr ? Expr : Expr ) *)
              ( both
                  (token QUESTION *> parse Nonterminal.Expr)
                  (token COLON *> parse Nonterminal.Expr <* token RPAREN)
              >>| fun (then_expr, else_expr) ->
                Conditional { condition = left; then_expr; else_expr } );
              (* P26  Expr -> ( Expr Binop Expr ) *)
              ( both (parse Nonterminal.Binop)
                  (parse Nonterminal.Expr <* token RPAREN)
              >>| fun (binop, right) -> BinaryOp { left; binop; right } );
              (* P28  Expr -> ( Expr ) *)
              token RPAREN *> return (Paren left);
              fail_expecting "'?', a binary operator, or ')'";
            ]
        in
        (* after ( : P27 starts with a Unop, the rest with an Expr *)
        let parenthesized =
          choice
            [
              (* P27  Expr -> ( Unop Expr ) *)
              ( both (parse Nonterminal.Unop)
                  (parse Nonterminal.Expr <* token RPAREN)
              >>| fun (unop, expr) -> UnaryOp (unop, expr) );
              parse Nonterminal.Expr >>= after_left;
            ]
        in
        choice
          [
            (* P24, P31 *)
            parse Nonterminal.Identifier >>= call_or_var;
            (* P32  Expr -> Literal *)
            (parse Nonterminal.Literal >>| fun literal -> LiteralExpr literal);
            (* P25 - P28 *)
            token LPAREN *> parenthesized;
            fail_expecting "an expression";
          ]
    | Nonterminal.Binop ->
        (* P33  Binop -> [+-*/%&|<>=] *)
        one_of "a binary operator"
          [
            (PLUS, Add);
            (MINUS, Subtract);
            (STAR, Multiply);
            (SLASH, Divide);
            (PERCENT, Modulo);
            (AMP, And);
            (BAR, Or);
            (LT, LessThan);
            (GT, GreaterThan);
            (EQ, Equal);
          ]
    | Nonterminal.Unop ->
        (* P34  Unop -> [~!] *)
        one_of "a unary operator" [ (TILDE, Negate); (BANG, Not) ]
    | Nonterminal.Type ->
        (* P37 - P39 *)
        one_of "a type"
          [ (KW_INT, IntType); (KW_BOOL, BoolType); (KW_STRING, StringType) ]
    | Nonterminal.Literal ->
        choice
          [
            (* P40  Literal -> Num *)
            (parse Nonterminal.Num >>| fun num -> NumLiteral num);
            (* P41, P42 *)
            one_of "a literal" [ (TRUE, True); (FALSE, False) ];
            (* P43  Literal -> String *)
            (parse Nonterminal.String >>| fun str -> StringLiteral str);
          ]
    | Nonterminal.MethodName ->
        (* P45  MethodName -> Identifier *)
        parse Nonterminal.Identifier >>| fun id -> MethodName id
    | Nonterminal.Var ->
        (* P50  Var -> Identifier *)
        parse Nonterminal.Identifier >>| fun id -> Var id
    | Nonterminal.Num -> (
        (* P51  Num -> [0-9]+ *)
        peek
        >>= function
        | INT n, _ -> skip *> return (Num n)
        | _ -> fail_expecting "an integer literal")
    | Nonterminal.String -> (
        (* P52  String -> " (string char)* " *)
        peek
        >>= function
        | STRING str, _ -> skip *> return (String str)
        | _ -> fail_expecting "a string literal")
    | Nonterminal.Identifier -> (
        (* P53  Identifier -> [a-zA-Z][a-zA-Z0-9_]* *)
        peek
        >>= function
        | IDENT name, _ -> skip *> return (Identifier name)
        | t, _ when Token.is_keyword t -> fail (Reserved_keyword t)
        | _ -> fail_expecting "an identifier")
  in
  p s
