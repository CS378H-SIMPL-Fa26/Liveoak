open Liveoak_support
open Liveoak_frontend
module T = Liveoak_sema.Typed_ast
module Var = T.Var
module Field = T.Field
module Binding = T.Binding
module Target = T.Target
module Method_ref = T.Method_ref
module Constructor_ref = T.Constructor_ref

module Expr = struct
  type binop = Iadd | Isub | Imul | Idiv | Imod | Ilt | Igt | Ieq | Req
  type unop = Ineg | Not

  type prim =
    | String_concat
    | String_repeat
    | String_compare
    | String_reverse
    | Cast_check of string
    | Instance_of of string

  type t = { desc : kind; ty : Ty.t; loc : Loc.t }

  and kind =
    | Lit of Ast.Expr.lit
    | Var of Binding.t
    | This
    | Null
    | New of Constructor_ref.t * t list
    | MethodCall of call
    | Unary of unop * t
    | Binary of binop * t * t
    | Cond of t * t * t
    | Prim of prim * t list
    | Resume of t * t option
    | Is_done of t

  and call = {
    receiver : t;
    target : Method_ref.t;
    actuals : t list;
    dispatch : dispatch;
  }

  and dispatch = T.Expr.dispatch = Virtual | Direct

  let string_of_binop : binop -> string = function
    | Iadd -> "i+"
    | Isub -> "i-"
    | Imul -> "i*"
    | Idiv -> "i/"
    | Imod -> "i%"
    | Ilt -> "i<"
    | Igt -> "i>"
    | Ieq -> "i="
    | Req -> "r="

  let string_of_unop : unop -> string = function Ineg -> "i~" | Not -> "!"

  let string_of_prim : prim -> string = function
    | String_concat -> "string-concat"
    | String_repeat -> "string-repeat"
    | String_compare -> "string-compare"
    | String_reverse -> "string-reverse"
    | Cast_check name -> "cast-check " ^ name
    | Instance_of name -> "instance-of " ^ name
end

module Stmt = struct
  type t = { desc : kind; loc : Loc.t }

  and kind =
    | Assign of Target.t * Expr.t
    | CallStmt of Expr.call
    | If of Expr.t * block * block
    | While of Expr.t * block
    | Break
    | Yield of Expr.t
    | Receive of Target.t * Expr.t
    | Return of Expr.t
    | Skip

  and block = t Nonempty.t
end

module Method = struct
  type intrinsic = T.Method.intrinsic =
    | Read_int
    | Read_bool
    | Read_string
    | Eof
    | Print_int
    | Print_bool
    | Print_string
    | Println

  type body = Source of Stmt.block | Intrinsic of intrinsic

  type t = {
    target : Method_ref.t;
    formals : Var.t list;
    locals : Var.t list;
    body : body;
    loc : Loc.t;
  }
end

module Constructor = struct
  type delegation = {
    target : Constructor_ref.t;
    actuals : Expr.t list;
    loc : Loc.t;
  }

  type t = {
    target : Constructor_ref.t;
    formals : Var.t list;
    locals : Var.t list;
    delegate : delegation option;
    body : Stmt.t list;
    loc : Loc.t;
  }
end

module Class = struct
  type t = {
    name : string;
    parent : string option;
    fields : Field.t list;
    constructors : Constructor.t list;
    methods : Method.t list;
    loc : Loc.t;
  }
end

type t = Program of Class.t list

(* The typed tree's printer, with [prim] in place of the nodes it replaces. *)
let rec sexp_of_expr (e : Expr.t) : Sexp.t =
  let desc =
    match e.desc with
    | Lit l -> Ast_printer.sexp_of_lit l
    | Var v -> Sexp.list ("var" :: T.binding_words v) []
    | This -> Sexp.list [ "this" ] []
    | Null -> Sexp.list [ "null" ] []
    | New (target, args) ->
        Sexp.list [ "new" ]
          (T.sexp_of_constructor_ref target :: List.map sexp_of_expr args)
    | MethodCall call -> sexp_of_call "invoke" call
    | Unary (op, e) ->
        Sexp.list [ "unary"; Expr.string_of_unop op ] [ sexp_of_expr e ]
    | Binary (op, l, r) ->
        Sexp.list
          [ "binary"; Expr.string_of_binop op ]
          [ sexp_of_expr l; sexp_of_expr r ]
    | Cond (c, a, b) ->
        Sexp.list [ "cond" ] [ sexp_of_expr c; sexp_of_expr a; sexp_of_expr b ]
    | Prim (prim, args) ->
        Sexp.list
          [ "prim"; Expr.string_of_prim prim ]
          (List.map sexp_of_expr args)
    | Resume (g, None) -> Sexp.list [ "next" ] [ sexp_of_expr g ]
    | Resume (g, Some v) ->
        Sexp.list [ "send" ] [ sexp_of_expr g; sexp_of_expr v ]
    | Is_done g -> Sexp.list [ "done" ] [ sexp_of_expr g ]
  in
  Sexp.list [ "typed"; Ty.to_string e.ty ] [ desc ]

and sexp_of_call name (call : Expr.call) =
  let name =
    match call.dispatch with Virtual -> name | Direct -> name ^ "-direct"
  in
  Sexp.list [ name ]
    (sexp_of_expr call.receiver
    :: T.sexp_of_method_ref call.target
    :: List.map sexp_of_expr call.actuals)

let rec sexp_of_stmt (s : Stmt.t) : Sexp.t =
  match s.desc with
  | Assign (t, e) -> Sexp.list ("assign" :: T.target_words t) [ sexp_of_expr e ]
  | CallStmt call -> sexp_of_call "invoke-stmt" call
  | If (c, then_, else_) ->
      Sexp.list ~box:V [ "if" ]
        [ sexp_of_expr c; sexp_of_block then_; sexp_of_block else_ ]
  | While (c, body) ->
      Sexp.list ~box:V [ "while" ] [ sexp_of_expr c; sexp_of_block body ]
  | Break -> Sexp.list [ "break" ] []
  | Yield e -> Sexp.list [ "yield" ] [ sexp_of_expr e ]
  | Receive (t, e) ->
      Sexp.list ("receive" :: T.target_words t) [ sexp_of_expr e ]
  | Return e -> Sexp.list [ "return" ] [ sexp_of_expr e ]
  | Skip -> Sexp.list [ "skip" ] []

and sexp_of_block (b : Stmt.block) =
  Sexp.list ~box:V [ "block" ] (List.map sexp_of_stmt (Nonempty.to_list b))

let sexp_of_method (m : Method.t) =
  let header =
    Sexp.Seq
      ( H,
        [
          Atom "method";
          Atom (Ty.to_string m.target.ret);
          Atom m.target.name;
          Sexp.list ~box:H [ "formals" ] (List.map T.sexp_of_var m.formals);
        ] )
  in
  let body =
    match m.body with
    | Source body -> sexp_of_block body
    | Intrinsic op -> Sexp.list [ "intrinsic"; T.string_of_intrinsic op ] []
  in
  Sexp.List
    ( V,
      [ header; Sexp.list [ "locals" ] (List.map T.sexp_of_var m.locals); body ]
    )

let sexp_of_constructor (c : Constructor.t) =
  let delegate =
    match c.delegate with
    | None -> []
    | Some d ->
        [
          Sexp.list [ "delegate" ]
            (T.sexp_of_constructor_ref d.target
            :: List.map sexp_of_expr d.actuals);
        ]
  in
  Sexp.list ~box:V
    [
      "constructor"; c.target.owner; string_of_int (List.length c.target.params);
    ]
    ([
       Sexp.list [ "formals" ] (List.map T.sexp_of_var c.formals);
       Sexp.list [ "locals" ] (List.map T.sexp_of_var c.locals);
     ]
    @ delegate
    @ [ Sexp.list ~box:V [ "body" ] (List.map sexp_of_stmt c.body) ])

let sexp_of_class (c : Class.t) =
  let parent = Option.map (fun p -> Sexp.list [ "extends"; p ] []) c.parent in
  Sexp.list ~box:V [ "class"; c.name ]
    (Option.to_list parent
    @ [
        Sexp.list ~box:V [ "fields" ] (List.map T.sexp_of_field c.fields);
        Sexp.list ~box:V [ "constructors" ]
          (List.map sexp_of_constructor c.constructors);
        Sexp.list ~box:V [ "methods" ] (List.map sexp_of_method c.methods);
      ])

let dump ppf (Program classes : t) =
  Sexp.pp ppf (Sexp.list ~box:V [ "program" ] (List.map sexp_of_class classes))

let unsupported_generator ~loc =
  Diag.errorf ~code:Error_code.E_TYPE_CHECK_OTHER ~loc
    "generator code generation is not implemented; use interpret -lo5"

let require_no_generators (Program classes) =
  let ty loc = function Ty.Gen _ -> unsupported_generator ~loc | _ -> () in
  let var (v : Var.t) = ty v.loc v.ty in
  List.iter
    (fun (c : Class.t) ->
      List.iter (fun (f : Field.t) -> ty f.loc f.ty) c.fields;
      List.iter
        (fun (m : Method.t) ->
          ty m.loc m.target.ret;
          List.iter var (m.formals @ m.locals))
        c.methods;
      List.iter
        (fun (k : Constructor.t) -> List.iter var (k.formals @ k.locals))
        c.constructors)
    classes
