open Liveoak_sema
open Wasm

let rec of_expr (e : Typed_ast.Expr.t) =
  match e.desc with
  | Lit (LString "") -> [] (* the runtime's LO_EMPTY_STRING *)
  | Lit (LString s) -> [ s ]
  | Lit (LInt _ | LBool _) | Var _ | This | Null -> []
  | New (_, actuals) -> List.concat_map of_expr actuals
  | MethodCall { receiver; target; actuals; _ } ->
      target.name :: List.concat_map of_expr (receiver :: actuals)
  | Unary (_, x) | Cast (_, x) | InstanceOf (x, _) -> of_expr x
  | Binary (_, l, r) -> of_expr l @ of_expr r
  | Cond (c, a, b) -> of_expr c @ of_expr a @ of_expr b

let rec of_stmt (s : Typed_ast.Stmt.t) =
  match s.desc with
  | Assign (_, e) | Return e -> of_expr e
  | CallStmt { receiver; target; actuals; _ } ->
      target.name :: List.concat_map of_expr (receiver :: actuals)
  | If (c, yes, no) -> of_expr c @ of_block yes @ of_block no
  | While (c, body) -> of_expr c @ of_block body
  | Break | Skip -> []

and of_block b = List.concat_map of_stmt (Liveoak_support.Nonempty.to_list b)

let of_class (c : Typed_ast.Class.t) =
  List.concat_map
    (fun (m : Typed_ast.Method.t) ->
      match m.body with Source b -> of_block b | Intrinsic _ -> [])
    c.methods
  @ List.concat_map
      (fun (k : Typed_ast.Constructor.t) ->
        Option.fold ~none:[]
          ~some:(fun (d : Typed_ast.Constructor.delegation) ->
            List.concat_map of_expr d.actuals)
          k.delegate
        @ List.concat_map of_stmt k.body)
      c.constructors

let data (Typed_ast.Program classes) =
  List.sort_uniq compare
    ([ "true"; "false"; "\n" ] @ List.concat_map of_class classes)
  |> List.map (fun bytes ->
      {
        Data.symbol = Abi_constants.literal_symbol bytes;
        section = Rodata;
        contents = [ Bytes bytes ];
      })
