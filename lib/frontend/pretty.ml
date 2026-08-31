open Liveoak_support

let rec pp_expr (ppf : Format.formatter) (e : Ast.expr) : unit =
  match e.desc with
  | Lit (LInt n) -> Format.fprintf ppf "%ld" n
  | Lit (LBool b) -> Format.fprintf ppf "%b" b
  | Lit (LString s) -> Format.pp_print_string ppf (String_lit.to_source s)
  | Var x -> Format.pp_print_string ppf x
  | Unary (op, e) ->
      Format.fprintf ppf "(%s%a)" (Ast_printer.string_of_unop op) pp_expr e
  | Binary (op, l, r) ->
      Format.fprintf ppf "(%a %s %a)" pp_expr l
        (Ast_printer.string_of_binop op)
        pp_expr r
  | Cond (c, a, b) ->
      Format.fprintf ppf "(%a ? %a : %a)" pp_expr c pp_expr a pp_expr b

let pp_var_decl (ppf : Format.formatter) (d : Ast.var_decl) : unit =
  Format.fprintf ppf "%s %s"
    (Ast_printer.string_of_ty d.vty)
    (String.concat ", " (Nonempty.to_list (Nonempty.map fst d.names)));
  Format.pp_print_string ppf ";"

let rec pp_stmt (ppf : Format.formatter) (s : Ast.stmt) : unit =
  match s.desc with
  | Assign (x, e) -> Format.fprintf ppf "%s = %a;" x pp_expr e
  | If (c, then_, else_) ->
      Format.fprintf ppf "@[<v 4>if (%a) {%a@]@,@[<v 4>} else {%a@]@,}" pp_expr
        c pp_block_items then_ pp_block_items else_
  | While (c, body) ->
      Format.fprintf ppf "@[<v 4>while (%a) {%a@]@,}" pp_expr c pp_block_items
        body
  | Break -> Format.pp_print_string ppf "break;"
  | Skip -> Format.pp_print_string ppf ";"

and pp_block_items (ppf : Format.formatter) (b : Ast.block) : unit =
  List.iter (fun d -> Format.fprintf ppf "@,%a" pp_var_decl d) b.bdecls;
  Nonempty.iter (fun s -> Format.fprintf ppf "@,%a" pp_stmt s) b.stmts

let pp_block (ppf : Format.formatter) (b : Ast.block) : unit =
  Format.fprintf ppf "@[<v 4>{%a@]@,}" pp_block_items b

let pp (ppf : Format.formatter) (Ast.Program { decls; block } : Ast.t) : unit =
  Format.fprintf ppf "@[<v>";
  List.iter (fun d -> Format.fprintf ppf "%a@," pp_var_decl d) decls;
  Format.fprintf ppf "%a@]" pp_block block

let to_string (p : Ast.t) : string = Format.asprintf "%a@." pp p
