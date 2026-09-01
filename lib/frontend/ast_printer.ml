open Liveoak_support

let string_of_ty : Ast.ty -> string = function
  | TInt -> "int"
  | TBool -> "bool"
  | TString -> "String"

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

let rec dump_expr (ppf : Format.formatter) (e : Ast.expr) : unit =
  match e.desc with
  | Lit (LInt n) -> Format.fprintf ppf "(int %ld)" n
  | Lit (LBool b) -> Format.fprintf ppf "(bool %b)" b
  | Lit (LString s) -> Format.fprintf ppf "(string %s)" (String_lit.to_source s)
  | Var x -> Format.fprintf ppf "(var %s)" x
  | Call (f, args) ->
      Format.fprintf ppf "@[<hv 2>(call %s" f;
      List.iter (fun a -> Format.fprintf ppf "@ %a" dump_expr a) args;
      Format.fprintf ppf ")@]"
  | Unary (op, e) ->
      Format.fprintf ppf "@[<hv 2>(unary %s@ %a)@]" (string_of_unop op)
        dump_expr e
  | Binary (op, l, r) ->
      Format.fprintf ppf "@[<hv 2>(binary %s@ %a@ %a)@]" (string_of_binop op)
        dump_expr l dump_expr r
  | Cond (c, a, b) ->
      Format.fprintf ppf "@[<hv 2>(cond@ %a@ %a@ %a)@]" dump_expr c dump_expr a
        dump_expr b

let dump_var_decl (ppf : Format.formatter) (d : Ast.var_decl) : unit =
  Format.fprintf ppf "@[<h>(decl %s" (string_of_ty d.vty);
  Nonempty.iter (fun (n, _) -> Format.fprintf ppf " %s" n) d.names;
  Format.fprintf ppf ")@]"

let rec dump_stmt (ppf : Format.formatter) (s : Ast.stmt) : unit =
  match s.desc with
  | Assign (x, e) ->
      Format.fprintf ppf "@[<hv 2>(assign %s@ %a)@]" x dump_expr e
  | If (c, then_, else_) ->
      Format.fprintf ppf "@[<v 2>(if@ %a@ %a@ %a)@]" dump_expr c dump_block
        then_ dump_block else_
  | While (c, body) ->
      Format.fprintf ppf "@[<v 2>(while@ %a@ %a)@]" dump_expr c dump_block body
  | Break -> Format.fprintf ppf "(break)"
  | Return e -> Format.fprintf ppf "@[<hv 2>(return@ %a)@]" dump_expr e
  | Skip -> Format.fprintf ppf "(skip)"

and dump_block (ppf : Format.formatter) (b : Ast.block) : unit =
  Format.fprintf ppf "@[<v 2>(block";
  List.iter (fun d -> Format.fprintf ppf "@ %a" dump_var_decl d) b.bdecls;
  Nonempty.iter (fun s -> Format.fprintf ppf "@ %a" dump_stmt s) b.stmts;
  Format.fprintf ppf ")@]"

let dump_method (ppf : Format.formatter) (m : Ast.method_decl) : unit =
  Format.fprintf ppf "@[<v 2>@[<h>(method %s %s (formals" (string_of_ty m.ret)
    m.mname;
  List.iter
    (fun (f : Ast.formal) ->
      Format.fprintf ppf " (%s %s)" (string_of_ty f.fty) f.fname)
    m.formals;
  Format.fprintf ppf ")@]@ %a)@]" dump_block m.body

let dump (ppf : Format.formatter) (Ast.Program methods : Ast.t) : unit =
  Format.fprintf ppf "@[<v 2>(program";
  List.iter (fun m -> Format.fprintf ppf "@ %a" dump_method m) methods;
  Format.fprintf ppf ")@]"
