open Liveoak_support

let rec pp_expr (ppf : Format.formatter) (e : Ast.Expr.t) : unit =
  match e.desc with
  | Lit (LInt n) -> Format.fprintf ppf "%ld" n
  | Lit (LBool b) -> Format.fprintf ppf "%b" b
  | Lit (LString s) -> Format.pp_print_string ppf (String_lit.to_source s)
  | Var x -> Format.pp_print_string ppf x
  | This -> Format.pp_print_string ppf "this"
  | Null -> Format.pp_print_string ppf "null"
  | New (name, args) -> Format.fprintf ppf "new %s(%a)" name pp_args args
  | MethodCall (receiver, name, args) ->
      Format.fprintf ppf "%a.%s(%a)" pp_receiver receiver name pp_args args
  | SuperCall (name, args) ->
      Format.fprintf ppf "super.%s(%a)" name pp_args args
  | Unary (op, e) ->
      Format.fprintf ppf "(%s%a)" (Ast_printer.string_of_unop op) pp_expr e
  | Binary (op, l, r) ->
      Format.fprintf ppf "(%a %s %a)" pp_expr l
        (Ast_printer.string_of_binop op)
        pp_expr r
  | Cond (c, a, b) ->
      Format.fprintf ppf "(%a ? %a : %a)" pp_expr c pp_expr a pp_expr b
  | Cast (ty, e) -> Format.fprintf ppf "((%s) %a)" (Ty.to_string ty) pp_expr e
  | InstanceOf (e, name) ->
      Format.fprintf ppf "(%a instanceof %s)" pp_expr e name

and pp_args ppf args =
  Format.pp_print_list
    ~pp_sep:(fun ppf () -> Format.pp_print_string ppf ", ")
    pp_expr ppf args

(* ObjName is a variable, [this], or a parenthesized expression. *)
and pp_receiver (ppf : Format.formatter) (e : Ast.Expr.t) : unit =
  match e.desc with
  | Var _ | This | Null -> pp_expr ppf e
  | _ -> Format.fprintf ppf "(%a)" pp_expr e

let pp_var_decl (ppf : Format.formatter) (d : Ast.Var_decl.t) : unit =
  Format.fprintf ppf "%s %s" (Ty.to_string d.ty)
    (String.concat ", " (Nonempty.to_list (Nonempty.map fst d.names)));
  Format.pp_print_string ppf ";"

let rec pp_stmt (ppf : Format.formatter) (s : Ast.Stmt.t) : unit =
  match s.desc with
  | Assign (x, e) -> Format.fprintf ppf "%s = %a;" x pp_expr e
  | CallStmt (receiver, name, args) ->
      Format.fprintf ppf "%a.%s(%a);" pp_receiver receiver name pp_args args
  | SuperCallStmt (name, args) ->
      Format.fprintf ppf "super.%s(%a);" name pp_args args
  | If (c, then_, else_) ->
      Format.fprintf ppf "@[<v 4>if (%a) {%a@]@,@[<v 4>} else {%a@]@,}" pp_expr
        c pp_block_items then_ pp_block_items else_
  | While (c, body) ->
      Format.fprintf ppf "@[<v 4>while (%a) {%a@]@,}" pp_expr c pp_block_items
        body
  | Break -> Format.pp_print_string ppf "break;"
  | Return e -> Format.fprintf ppf "return %a;" pp_expr e
  | Yield e -> Format.fprintf ppf "yield %a;" pp_expr e
  | Receive (x, e) -> Format.fprintf ppf "%s = yield %a;" x pp_expr e
  | Skip -> Format.pp_print_string ppf ";"

(* Declarations then statements, each on its own line of the enclosing box. *)
and pp_items (ppf : Format.formatter) (decls : Ast.Var_decl.t list)
    (stmts : Ast.Stmt.t list) : unit =
  List.iter (fun d -> Format.fprintf ppf "@,%a" pp_var_decl d) decls;
  List.iter (fun s -> Format.fprintf ppf "@,%a" pp_stmt s) stmts

and pp_block_items (ppf : Format.formatter) (b : Ast.Stmt.block) : unit =
  pp_items ppf b.decls (Nonempty.to_list b.stmts)

let pp_block (ppf : Format.formatter) (b : Ast.Stmt.block) : unit =
  Format.fprintf ppf "@[<v 4>{%a@]@,}" pp_block_items b

let pp_method (ppf : Format.formatter) (m : Ast.Method.t) : unit =
  let formal (f : Ast.Formal.t) =
    Printf.sprintf "%s %s" (Ty.to_string f.ty) f.name
  in
  Format.fprintf ppf "@[<v 4>%s %s(%s) {%a@]@,}" (Ty.to_string m.ret) m.name
    (String.concat ", " (List.map formal m.formals))
    pp_block_items m.body

let pp_constructor ppf (c : Ast.Constructor.t) =
  let formal (f : Ast.Formal.t) =
    Printf.sprintf "%s %s" (Ty.to_string f.ty) f.name
  in
  Format.fprintf ppf "@[<v 4>%s(%s) {" c.name
    (String.concat ", " (List.map formal c.formals));
  Option.iter
    (function
      | Ast.Constructor.This args ->
          Format.fprintf ppf "@,this(%a);" pp_args args
      | Super args -> Format.fprintf ppf "@,super(%a);" pp_args args)
    c.delegate;

  pp_items ppf c.decls c.stmts;
  Format.fprintf ppf "@]@,}"

let pp_class (ppf : Format.formatter) (c : Ast.Class.t) : unit =
  (* Every section opener begins a line and its own box, so members indent
     relative to the line rather than to the column the opener landed on. *)
  let section :
      'a. string -> (Format.formatter -> 'a -> unit) -> 'a list -> unit =
   fun header pp_item items ->
    Format.fprintf ppf "@[<v 4>%s" header;
    List.iter (fun item -> Format.fprintf ppf "@,%a" pp_item item) items;
    Format.fprintf ppf "@]@,"
  in
  let header =
    match c.parent with
    | None -> Printf.sprintf "class %s" c.name
    | Some parent -> Printf.sprintf "class %s extends %s" c.name parent
  in
  let after_fields =
    match c.fields with
    | [] -> header ^ " ()"
    | fields ->
        section (header ^ " (") pp_var_decl fields;
        ")"
  in

  let after_constructors =
    match c.constructors with
    | None -> after_fields
    | Some constructors ->
        section (after_fields ^ " [") pp_constructor
          (Nonempty.to_list constructors);
        "]"
  in
  section (after_constructors ^ " {") pp_method c.methods;
  Format.pp_print_string ppf "}"

let pp (ppf : Format.formatter) (program : Ast.t) : unit =
  Format.fprintf ppf "@[<v>";
  (match program with
  | ClassProgram classes ->
      List.iteri
        (fun i class_ ->
          if i > 0 then Format.fprintf ppf "@,@,";
          pp_class ppf class_)
        classes);
  Format.fprintf ppf "@]"

let to_string (p : Ast.t) : string = Format.asprintf "%a@." pp p
