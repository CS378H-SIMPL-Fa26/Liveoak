open Liveoak_support

let string_of_binop : Ast.Expr.binop -> string = function
  | Add -> "+"
  | Sub -> "-"
  | Mul -> "*"
  | Div -> "/"
  | Mod -> "%"
  | And -> "&"
  | Or -> "|"
  | Lt -> "<"
  | Gt -> ">"
  | Eq -> "="

let string_of_unop : Ast.Expr.unop -> string = function
  | Neg -> "~"
  | Not -> "!"

let sexp_of_lit : Ast.Expr.lit -> Sexp.t = function
  | LInt n -> Sexp.list [ "int"; Int32.to_string n ] []
  | LBool b -> Sexp.list [ "bool"; string_of_bool b ] []
  | LString s -> Sexp.list [ "string"; String_lit.to_source s ] []

let rec sexp_of_expr (e : Ast.Expr.t) : Sexp.t =
  match e.desc with
  | Lit l -> sexp_of_lit l
  | Var x -> Sexp.list [ "var"; x ] []
  | This -> Sexp.list [ "this" ] []
  | Null -> Sexp.list [ "null" ] []
  | New (name, args) -> Sexp.list [ "new"; name ] (List.map sexp_of_expr args)
  | MethodCall (receiver, name, args) ->
      Sexp.list [ "invoke" ]
        (sexp_of_expr receiver :: Atom name :: List.map sexp_of_expr args)
  | SuperCall (name, args) ->
      Sexp.list [ "super-invoke"; name ] (List.map sexp_of_expr args)
  | Unary (op, e) -> Sexp.list [ "unary"; string_of_unop op ] [ sexp_of_expr e ]
  | Binary (op, l, r) ->
      Sexp.list
        [ "binary"; string_of_binop op ]
        [ sexp_of_expr l; sexp_of_expr r ]
  | Cond (c, a, b) ->
      Sexp.list [ "cond" ] [ sexp_of_expr c; sexp_of_expr a; sexp_of_expr b ]
  | Cast (ty, e) -> Sexp.list [ "cast"; Ty.to_string ty ] [ sexp_of_expr e ]
  | InstanceOf (e, name) ->
      Sexp.list [ "instanceof" ] [ sexp_of_expr e; Atom name ]

let sexp_of_var_decl (d : Ast.Var_decl.t) : Sexp.t =
  Sexp.list ~box:H
    [ "decl"; Ty.to_string d.ty ]
    (List.map (fun (n, _) -> Sexp.Atom n) (Nonempty.to_list d.names))

let rec sexp_of_stmt (s : Ast.Stmt.t) : Sexp.t =
  match s.desc with
  | Assign (x, e) -> Sexp.list [ "assign"; x ] [ sexp_of_expr e ]
  | CallStmt (receiver, name, args) ->
      Sexp.list [ "invoke-stmt" ]
        (sexp_of_expr receiver :: Atom name :: List.map sexp_of_expr args)
  | SuperCallStmt (name, args) ->
      Sexp.list [ "super-invoke-stmt"; name ] (List.map sexp_of_expr args)
  | If (c, then_, else_) ->
      Sexp.list ~box:V [ "if" ]
        [ sexp_of_expr c; sexp_of_block then_; sexp_of_block else_ ]
  | While (c, body) ->
      Sexp.list ~box:V [ "while" ] [ sexp_of_expr c; sexp_of_block body ]
  | Break -> Sexp.list [ "break" ] []
  | Return e -> Sexp.list [ "return" ] [ sexp_of_expr e ]
  | Yield e -> Sexp.list [ "yield" ] [ sexp_of_expr e ]
  | Receive (x, e) -> Sexp.list [ "receive"; x ] [ sexp_of_expr e ]
  | Skip -> Sexp.list [ "skip" ] []

and sexp_of_block (b : Ast.Stmt.block) : Sexp.t =
  Sexp.list ~box:V [ "block" ]
    (List.map sexp_of_var_decl b.decls
    @ List.map sexp_of_stmt (Nonempty.to_list b.stmts))

let sexp_of_formal (f : Ast.Formal.t) : Sexp.t =
  Sexp.list ~box:H [ Ty.to_string f.ty; f.name ] []

let sexp_of_method (m : Ast.Method.t) : Sexp.t =
  let header =
    Sexp.Seq
      ( H,
        [
          Atom "method";
          Atom (Ty.to_string m.ret);
          Atom m.name;
          Sexp.list ~box:H [ "formals" ] (List.map sexp_of_formal m.formals);
        ] )
  in
  Sexp.List (V, [ header; sexp_of_block m.body ])

let sexp_of_constructor (c : Ast.Constructor.t) : Sexp.t =
  let delegate =
    Option.map
      (function
        | Ast.Constructor.This args ->
            Sexp.list [ "delegate" ] (List.map sexp_of_expr args)
        | Super args ->
            Sexp.list [ "super-delegate" ] (List.map sexp_of_expr args))
      c.delegate
  in
  let body =
    Sexp.list ~box:V [ "body" ]
      (List.map sexp_of_var_decl c.decls @ List.map sexp_of_stmt c.stmts)
  in
  Sexp.list ~box:V [ "constructor"; c.name ]
    (Sexp.list ~box:H [ "formals" ] (List.map sexp_of_formal c.formals)
     :: Option.to_list delegate
    @ [ body ])

let sexp_of_class (c : Ast.Class.t) : Sexp.t =
  let constructors =
    Option.fold ~none:[] ~some:Nonempty.to_list c.constructors
  in
  let parent = Option.map (fun p -> Sexp.list [ "extends"; p ] []) c.parent in
  Sexp.list ~box:V [ "class"; c.name ]
    (Option.to_list parent
    @ [
        Sexp.list ~box:V [ "fields" ] (List.map sexp_of_var_decl c.fields);
        Sexp.list ~box:V [ "constructors" ]
          (List.map sexp_of_constructor constructors);
        Sexp.list ~box:V [ "methods" ] (List.map sexp_of_method c.methods);
      ])

let dump (ppf : Format.formatter) (program : Ast.t) : unit =
  let items =
    match program with ClassProgram classes -> List.map sexp_of_class classes
  in
  Sexp.pp ppf (Sexp.list ~box:V [ "program" ] items)
