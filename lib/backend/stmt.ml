(* Statements leave the operand stack as they found it; a return branches
   to the function's outermost block with its value. *)

module T = Liveoak_sema.Typed_ast
open Asm

(* Labels are counted from the function's outermost block, index 0, which a
   return branches to; [depth] is how many enclose the current statement. *)
type control = { depth : int; loop_exit : int option }

let body = { depth = 1; loop_exit = None }

let branch control index =
  instruction ("br " ^ Int.to_string (control.depth - 1 - index))

let rec emit (env : Env.t) control (s : T.Stmt.t) =
  match s.desc with
  | Assign (Local v, e) ->
      if Abi.is_pointer v.ty then
        local_get env.fp ^ Expr.emit env e
        ^ store (Abi.root_offset (Env.root_of env v))
      else Expr.emit env e ^ local_set (v.slot + 1)
  | Assign (Field f, e) ->
      (* The value is computed before `this` is loaded, since it may collect;
         nothing collects between the two, so a wasm local holds it whatever
         its type. Pointer stores go through the write barrier the ABI
         mandates. *)
      Env.with_temps env (fun () ->
          let value = Env.hold env TInt in
          Env.park env value (Expr.emit env e)
          ^ Env.this env
          ^
          if Abi.is_pointer f.ty then
            int (Abi.field_offset f.index)
            ^ Env.unpark env value ^ call "lo_gc_write_barrier"
          else Env.unpark env value ^ store (Abi.field_offset f.index))
  | CallStmt c -> Expr.dispatch env c
  | If (c, yes, no) ->
      let inner = { control with depth = control.depth + 1 } in
      Expr.emit env c ^ instruction "if" ^ block env inner yes
      ^ instruction "else" ^ block env inner no ^ instruction "end_if"
  | While (c, body) ->
      (* The block is the loop's exit; inside, depth 0 repeats the loop and
         depth 1 leaves it. *)
      let inner =
        { depth = control.depth + 2; loop_exit = Some control.depth }
      in
      instruction "block" ^ instruction "loop" ^ Expr.emit env c
      ^ instruction "i32.eqz" ^ instruction "br_if 1" ^ block env inner body
      ^ instruction "br 0" ^ instruction "end_loop" ^ instruction "end_block"
  | Break -> (
      match control.loop_exit with
      | Some index -> branch control index
      | None -> invalid_arg "Stmt.emit: break outside a loop")
  | Return e -> Expr.emit env e ^ branch control 0
  | Skip -> ""

and block env control (b : T.Stmt.block) =
  String.concat ""
    (List.map (emit env control) (Liveoak_support.Nonempty.to_list b))
