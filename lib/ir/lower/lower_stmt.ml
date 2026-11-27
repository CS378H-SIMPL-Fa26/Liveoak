open Liveoak_frontend
open Loir
open Operand
open Instr
open Terminator
open Loir_builder
open Core.Result.Let_syntax
module T = Dast

(* Storing a reference into a field goes through the collector's barrier. *)
let is_pointer_ty : Ty.t -> bool = function
  | Ty.String | Ty.Class _ | Ty.Null | Ty.Gen _ -> true
  | Ty.Int | Ty.Bool | Ty.Void -> false

let store builder (target : T.Target.t) value =
  match target with
  | Local var -> emit builder (Copy { dest = var.name; src = value })
  | Field field ->
      let offset = Offset.Field field.index in
      if is_pointer_ty field.ty then
        emit builder (Gc_write_barrier { base = Var "this"; offset; value })
      else emit builder (Store { base = Var "this"; offset; value })

let mark ~debug builder loc =
  let line = Liveoak_support.Loc.line loc in
  if debug && line > 0 then emit builder (Source_line line) else Ok builder

let rec lower ~debug builder loop_exit (stmt : T.Stmt.t) =
  let open T.Stmt in
  let%bind builder =
    match stmt.desc with
    | Skip | While _ -> Ok builder
    | _ -> mark ~debug builder stmt.loc
  in
  match stmt.desc with
  | Assign (target, value) ->
      let%bind builder, value = Lower_expr.lower builder value in
      store builder target value
  | CallStmt call ->
      let%bind builder, _ = Lower_expr.call builder call in
      Ok builder
  | If (condition, yes, no) ->
      lower_if ~debug builder loop_exit condition yes no
  | While (condition, body) ->
      lower_while ~debug builder stmt.loc condition body
  | Break -> (
      match loop_exit with
      | Some label -> terminate builder (Br label)
      | None -> Error Lower_error.Break_outside_loop)
  | Return value ->
      let%bind builder, value = Lower_expr.lower builder value in
      terminate builder (Ret (Some value))
  | Yield value ->
      let%bind builder, value = Lower_expr.lower builder value in
      let builder, resume = fresh_block builder "yield resume" in
      let%bind builder =
        terminate builder
          (Suspend { value; resume = resume.label; receive = None })
      in
      start_block builder resume
  | Receive (target, value) ->
      let ty =
        match target with
        | T.Target.Local var -> var.ty
        | T.Target.Field field -> field.ty
      in
      let%bind builder, value = Lower_expr.lower builder value in
      let builder, received = fresh_local builder (lower_ty ty) in
      let builder, resume = fresh_block builder "yield resume" in
      let%bind builder =
        terminate builder
          (Suspend { value; resume = resume.label; receive = Some received })
      in
      let%bind builder = start_block builder resume in
      store builder target (Var received)
  | Skip -> Ok builder

and lower_list ~debug builder loop_exit stmts =
  Core.List.fold_result stmts ~init:builder ~f:(fun builder stmt ->
      if is_open builder then lower ~debug builder loop_exit stmt
      else Ok builder)

and block ~debug builder loop_exit block =
  lower_list ~debug builder loop_exit (Liveoak_support.Nonempty.to_list block)

and lower_if ~debug builder loop_exit condition yes no =
  let builder, if_true, if_false, join =
    fresh_blocks builder "if true" "if false" "if join"
  in
  let%bind builder =
    Lower_expr.branch builder condition ~if_true:if_true.label
      ~if_false:if_false.label
  in
  let%bind builder = start_block builder if_true in
  let%bind builder = block ~debug builder loop_exit yes in
  let yes_reaches_join = is_open builder in
  let%bind builder =
    if yes_reaches_join then terminate builder (Br join.label) else Ok builder
  in
  let%bind builder = start_block builder if_false in
  let%bind builder = block ~debug builder loop_exit no in
  let no_reaches_join = is_open builder in
  let%bind builder =
    if no_reaches_join then terminate builder (Br join.label) else Ok builder
  in
  if yes_reaches_join || no_reaches_join then start_block builder join
  else Ok builder

and lower_while ~debug builder loc condition body =
  let builder, condition_block, body_block, exit_block =
    fresh_blocks builder "while condition" "while body" "while exit"
  in
  let%bind builder = terminate builder (Br condition_block.label) in
  let%bind builder = start_block builder condition_block in
  let%bind builder = mark ~debug builder loc in
  let%bind builder =
    Lower_expr.branch builder condition ~if_true:body_block.label
      ~if_false:exit_block.label
  in
  let%bind builder = start_block builder body_block in
  let%bind builder = block ~debug builder (Some exit_block.label) body in
  let%bind builder =
    if is_open builder then terminate builder (Br condition_block.label)
    else Ok builder
  in
  start_block builder exit_block
