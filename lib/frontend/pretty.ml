open Liveoak_support

let rec pp_expr (ppf : Format.formatter) (e : Ast.expr) : unit =
  match e.desc with
  | Lit (LInt n) -> Format.fprintf ppf "%ld" n
  | Lit (LBool b) -> Format.fprintf ppf "%b" b
  | Lit (LString s) -> Format.pp_print_string ppf (String_lit.to_source s)
  | Var x -> Format.pp_print_string ppf x
  | Call (f, args) ->
      Format.fprintf ppf "%s(" f;
      List.iteri
        (fun i a ->
          if i > 0 then Format.pp_print_string ppf ", ";
          pp_expr ppf a)
        args;
      Format.pp_print_string ppf ")"
  | This -> Format.pp_print_string ppf "this"
  | Null -> Format.pp_print_string ppf "null"
  | New (name, args) -> Format.fprintf ppf "new %s(%a)" name pp_args args
  | MethodCall (receiver, name, args) ->
      Format.fprintf ppf "%a.%s(%a)" pp_receiver receiver name pp_args args
  | Unary (op, e) ->
      Format.fprintf ppf "(%s%a)" (Ast_printer.string_of_unop op) pp_expr e
  | Binary (op, l, r) ->
      Format.fprintf ppf "(%a %s %a)" pp_expr l
        (Ast_printer.string_of_binop op)
        pp_expr r
  | Cond (c, a, b) ->
      Format.fprintf ppf "(%a ? %a : %a)" pp_expr c pp_expr a pp_expr b

and pp_args ppf args =
  Format.pp_print_list
    ~pp_sep:(fun ppf () -> Format.pp_print_string ppf ", ")
    pp_expr ppf args

(* ObjName is a variable, [this], or a parenthesized expression. *)
and pp_receiver (ppf : Format.formatter) (e : Ast.expr) : unit =
  match e.desc with
  | Var _ | This | Null -> pp_expr ppf e
  | _ -> Format.fprintf ppf "(%a)" pp_expr e

let pp_var_decl (ppf : Format.formatter) (d : Ast.var_decl) : unit =
  Format.fprintf ppf "%s %s"
    (Ast_printer.string_of_ty d.vty)
    (String.concat ", " (Nonempty.to_list (Nonempty.map fst d.names)));
  Format.pp_print_string ppf ";"

let rec pp_stmt (ppf : Format.formatter) (s : Ast.stmt) : unit =
  match s.desc with
  | Assign (x, e) -> Format.fprintf ppf "%s = %a;" x pp_expr e
  | CallStmt (receiver, name, args) ->
      Format.fprintf ppf "%a.%s(%a);" pp_receiver receiver name pp_args args
  | If (c, then_, else_) ->
      Format.fprintf ppf "@[<v 4>if (%a) {%a@]@,@[<v 4>} else {%a@]@,}" pp_expr
        c pp_block_items then_ pp_block_items else_
  | While (c, body) ->
      Format.fprintf ppf "@[<v 4>while (%a) {%a@]@,}" pp_expr c pp_block_items
        body
  | Break -> Format.pp_print_string ppf "break;"
  | Return e -> Format.fprintf ppf "return %a;" pp_expr e
  | Skip -> Format.pp_print_string ppf ";"

(* Declarations then statements, each on its own line of the enclosing box. *)
and pp_items (ppf : Format.formatter) (decls : Ast.var_decl list)
    (stmts : Ast.stmt list) : unit =
  List.iter (fun d -> Format.fprintf ppf "@,%a" pp_var_decl d) decls;
  List.iter (fun s -> Format.fprintf ppf "@,%a" pp_stmt s) stmts

and pp_block_items (ppf : Format.formatter) (b : Ast.block) : unit =
  pp_items ppf b.bdecls (Nonempty.to_list b.stmts)

let pp_block (ppf : Format.formatter) (b : Ast.block) : unit =
  Format.fprintf ppf "@[<v 4>{%a@]@,}" pp_block_items b

let pp_method (ppf : Format.formatter) (m : Ast.method_decl) : unit =
  let formal (f : Ast.formal) =
    Printf.sprintf "%s %s" (Ast_printer.string_of_ty f.fty) f.fname
  in
  Format.fprintf ppf "@[<v 4>%s %s(%s) {%a@]@,}"
    (Ast_printer.string_of_ty m.ret)
    m.mname
    (String.concat ", " (List.map formal m.formals))
    pp_block_items m.body

let pp_constructor ppf (c : Ast.constructor_decl) =
  let formal (f : Ast.formal) =
    Printf.sprintf "%s %s" (Ast_printer.string_of_ty f.fty) f.fname
  in
  Format.fprintf ppf "@[<v 4>%s(%s) {" c.ctor_name
    (String.concat ", " (List.map formal c.ctor_formals));
  Option.iter
    (fun args -> Format.fprintf ppf "@,this(%a);" pp_args args)
    c.ctor_delegate;
  pp_items ppf c.ctor_decls c.ctor_stmts;
  Format.fprintf ppf "@]@,}"

let pp_class ppf (c : Ast.class_decl) =
  Format.fprintf ppf "@[<v 2>class %s (" c.class_name;
  List.iter (fun field -> Format.fprintf ppf "@ %a" pp_var_decl field) c.fields;
  Format.fprintf ppf "@])";
  (match c.constructors with
  | None -> ()
  | Some constructors ->
      Format.fprintf ppf " @[<v 2>[";
      Nonempty.iter
        (fun constructor ->
          Format.fprintf ppf "@ %a" pp_constructor constructor)
        constructors;
      Format.fprintf ppf "@ ]@]");
  Format.fprintf ppf " @[<v 2>{";
  List.iter
    (fun method_ -> Format.fprintf ppf "@ %a" pp_method method_)
    c.methods;
  Format.fprintf ppf "@ }@]"

let pp (ppf : Format.formatter) (program : Ast.t) : unit =
  Format.fprintf ppf "@[<v>";
  (match program with
  | Ast.Program methods ->
      List.iteri
        (fun i method_ ->
          if i > 0 then Format.fprintf ppf "@,@,";
          pp_method ppf method_)
        methods
  | ClassProgram classes ->
      List.iteri
        (fun i class_ ->
          if i > 0 then Format.fprintf ppf "@,@,";
          pp_class ppf class_)
        classes);
  Format.fprintf ppf "@]"

let to_string (p : Ast.t) : string = Format.asprintf "%a@." pp p
