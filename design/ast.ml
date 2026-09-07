(** LiveOak-2 syntax as one GADT: a kind per nonterminal, a constructor per
    production in handout order, tags inline, [sexp_of] derived. *)

open Sexplib0.Sexp_conv

(* ---- Productions ------------------------------------------------------- *)

type _ node =
  (* P2   Program -> MethodDecl* *)
  | Program : [ `MethodDecl ] node list -> [ `Program ] node
  (* P7   MethodDecl -> Type MethodName ( Formals? ) { VarDecl* Stmt+ } *)
  | MethodDecl : {
      lo_type : [ `Type ] node;
      method_name : [ `MethodName ] node;
      formals : [ `Formals ] node option;
      var_decls : [ `VarDecl ] node list;
      stmts : [ `Stmt ] node Nonempty_list.t;
    }
      -> [ `MethodDecl ] node
  (* P9   Formals -> Type Identifier ( , Type Identifier )* *)
  | Formals :
      ([ `Type ] node * [ `Identifier ] node) Nonempty_list.t
      -> [ `Formals ] node
  (* P10  Actuals -> Expr ( , Expr )* *)
  | Actuals : [ `Expr ] node Nonempty_list.t -> [ `Actuals ] node
  (* P11  VarDecl -> Type Identifier ( , Identifier )* ; *)
  | VarDecl :
      [ `Type ] node * [ `Identifier ] node Nonempty_list.t
      -> [ `VarDecl ] node
  (* P12  Block -> { VarDecl* Stmt+ } *)
  | Block :
      [ `VarDecl ] node list * [ `Stmt ] node Nonempty_list.t
      -> [ `Block ] node
  (* P13  Stmt -> return Expr ; *)
  | Return : [ `Expr ] node -> [ `Stmt ] node
  (* P14  Stmt -> if ( Expr ) Block else Block *)
  | If : {
      condition : [ `Expr ] node;
      then_block : [ `Block ] node;
      else_block : [ `Block ] node;
    }
      -> [ `Stmt ] node
  (* P15  Stmt -> while ( Expr ) Block *)
  | While : [ `Expr ] node * [ `Block ] node -> [ `Stmt ] node
  (* P16  Stmt -> break ; *)
  | Break : [ `Stmt ] node
  (* P17  Stmt -> Var = Expr ; *)
  | Assign : [ `Var ] node * [ `Expr ] node -> [ `Stmt ] node
  (* P18  Stmt -> ; *)
  | EmptyStmt : [ `Stmt ] node
  (* P24  Expr -> MethodName ( Actuals? ) *)
  | MethodCall :
      [ `MethodName ] node * [ `Actuals ] node option
      -> [ `Expr ] node
  (* P25  Expr -> ( Expr ? Expr : Expr ) *)
  | Conditional : {
      condition : [ `Expr ] node;
      then_expr : [ `Expr ] node;
      else_expr : [ `Expr ] node;
    }
      -> [ `Expr ] node
  (* P26  Expr -> ( Expr Binop Expr ) *)
  | BinaryOp : {
      left : [ `Expr ] node;
      binop : [ `Binop ] node;
      right : [ `Expr ] node;
    }
      -> [ `Expr ] node
  (* P27  Expr -> ( Unop Expr ) *)
  | UnaryOp : [ `Unop ] node * [ `Expr ] node -> [ `Expr ] node
  (* P28  Expr -> ( Expr ) *)
  | Paren : [ `Expr ] node -> [ `Expr ] node
  (* P31  Expr -> Var *)
  | VarExpr : [ `Var ] node -> [ `Expr ] node
  (* P32  Expr -> Literal *)
  | LiteralExpr : [ `Literal ] node -> [ `Expr ] node
  (* P33  Binop -> [+-*/%&|<>=] *)
  | Add : [ `Binop ] node
  | Subtract : [ `Binop ] node
  | Multiply : [ `Binop ] node
  | Divide : [ `Binop ] node
  | Modulo : [ `Binop ] node
  | And : [ `Binop ] node
  | Or : [ `Binop ] node
  | LessThan : [ `Binop ] node
  | GreaterThan : [ `Binop ] node
  | Equal : [ `Binop ] node
  (* P34  Unop -> [~!] *)
  | Negate : [ `Unop ] node
  | Not : [ `Unop ] node
  (* P37  Type -> int *)
  | IntType : [ `Type ] node
  (* P38  Type -> bool *)
  | BoolType : [ `Type ] node
  (* P39  Type -> String *)
  | StringType : [ `Type ] node
  (* P40  Literal -> Num *)
  | NumLiteral : [ `Num ] node -> [ `Literal ] node
  (* P41  Literal -> true *)
  | True : [ `Literal ] node
  (* P42  Literal -> false *)
  | False : [ `Literal ] node
  (* P43  Literal -> String *)
  | StringLiteral : [ `String ] node -> [ `Literal ] node
  (* P45  MethodName -> Identifier *)
  | MethodName : [ `Identifier ] node -> [ `MethodName ] node
  (* P50  Var -> Identifier *)
  | Var : [ `Identifier ] node -> [ `Var ] node
  (* P51  Num -> [0-9]+ *)
  | Num : int32 -> [ `Num ] node
  (* P52  String -> " (string char)* " *)
  | String : string -> [ `String ] node
  (* P53  Identifier -> [a-zA-Z][a-zA-Z0-9_]* *)
  | Identifier : string -> [ `Identifier ] node
[@@deriving sexp_of]

(** The derived converter takes a converter for the phantom index, which is
    never inhabited; hide that argument. *)
let sexp_of_node (n : _ node) : Sexplib0.Sexp.t = sexp_of_node sexp_of_opaque n

(* ---- Nonterminal witness ----------------------------------------------- *)

(** Value-level witness of the kinds, for the parser to dispatch on. *)
module Nonterminal = struct
  type _ t =
    | Program : [ `Program ] t
    | MethodDecl : [ `MethodDecl ] t
    | Formals : [ `Formals ] t
    | Actuals : [ `Actuals ] t
    | VarDecl : [ `VarDecl ] t
    | Block : [ `Block ] t
    | Stmt : [ `Stmt ] t
    | Expr : [ `Expr ] t
    | Binop : [ `Binop ] t
    | Unop : [ `Unop ] t
    | Type : [ `Type ] t
    | Literal : [ `Literal ] t
    | MethodName : [ `MethodName ] t
    | Var : [ `Var ] t
    | Num : [ `Num ] t
    | String : [ `String ] t
    | Identifier : [ `Identifier ] t
end
