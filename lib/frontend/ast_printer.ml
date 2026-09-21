open Liveoak_support

let string_of_ty : Ast.ty -> string = function
  | TInt -> "int"
  | TBool -> "bool"
  | TString -> "String"
  | TClass name -> name
  | TNull -> "null"
  | TVoid -> "void"

let string_of_binop : Ast.binop -> string = function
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

let string_of_unop : Ast.unop -> string = function Neg -> "~" | Not -> "!"

let sexp_of_lit : Ast.lit -> Sexp.t = function
  | LInt n -> Sexp.list [ "int"; Int32.to_string n ] []
  | LBool b -> Sexp.list [ "bool"; string_of_bool b ] []
  | LString s -> Sexp.list [ "string"; String_lit.to_source s ] []

let rec sexp_of_expr (e : Ast.expr) : Sexp.t =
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
  | Cast (ty, e) -> Sexp.list [ "cast"; string_of_ty ty ] [ sexp_of_expr e ]
  | InstanceOf (e, name) ->
      Sexp.list [ "instanceof" ] [ sexp_of_expr e; Atom name ]

let sexp_of_var_decl (d : Ast.var_decl) : Sexp.t =
  Sexp.list ~box:H
    [ "decl"; string_of_ty d.vty ]
    (List.map (fun (n, _) -> Sexp.Atom n) (Nonempty.to_list d.names))

let rec sexp_of_stmt (s : Ast.stmt) : Sexp.t =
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
  | Skip -> Sexp.list [ "skip" ] []

and sexp_of_block (b : Ast.block) : Sexp.t =
  Sexp.list ~box:V [ "block" ]
    (List.map sexp_of_var_decl b.bdecls
    @ List.map sexp_of_stmt (Nonempty.to_list b.stmts))

let sexp_of_formal (f : Ast.formal) : Sexp.t =
  Sexp.list ~box:H [ string_of_ty f.fty; f.fname ] []

let sexp_of_method (m : Ast.method_decl) : Sexp.t =
  let header =
    Sexp.Seq
      ( H,
        [
          Atom "method";
          Atom (string_of_ty m.ret);
          Atom m.mname;
          Sexp.list ~box:H [ "formals" ] (List.map sexp_of_formal m.formals);
        ] )
  in
  Sexp.List (V, [ header; sexp_of_block m.body ])

let sexp_of_constructor (c : Ast.constructor_decl) : Sexp.t =
  let delegate =
    Option.map
      (function
        | Ast.This args -> Sexp.list [ "delegate" ] (List.map sexp_of_expr args)
        | Super args ->
            Sexp.list [ "super-delegate" ] (List.map sexp_of_expr args))
      c.ctor_delegate
  in
  let body =
    Sexp.list ~box:V [ "body" ]
      (List.map sexp_of_var_decl c.ctor_decls
      @ List.map sexp_of_stmt c.ctor_stmts)
  in
  Sexp.list ~box:V
    [ "constructor"; c.ctor_name ]
    (Sexp.list ~box:H [ "formals" ] (List.map sexp_of_formal c.ctor_formals)
     :: Option.to_list delegate
    @ [ body ])

let sexp_of_class (c : Ast.class_decl) : Sexp.t =
  let constructors =
    Option.fold ~none:[] ~some:Nonempty.to_list c.constructors
  in
  let parent = Option.map (fun p -> Sexp.list [ "extends"; p ] []) c.parent in
  Sexp.list ~box:V [ "class"; c.class_name ]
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
