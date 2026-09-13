open Wasm
module T = Liveoak_sema.Typed_ast

(* Labels are counted from the function's outermost block, index 0, which a
   return branches to; [depth] is how many enclose the current statement. *)
type control = { depth : int; loop_exit : int option }

let body = { depth = 1; loop_exit = None }
let branch control index = [ Instr.Br (control.depth - 1 - index) ]
let return_ frame = Frame.set_result frame @ branch body 0

let rec emit frame control (s : T.Stmt.t) : Instr.t list =
  match s.desc with
  | Assign (Local v, e) -> Frame.write frame v (Expr.emit frame e)
  | Assign (Field f, e) ->
      (* The value is computed before `this` is loaded, since it may collect;
         nothing collects between the two, so a wasm local holds it whatever
         its type. Pointer stores go through the write barrier the ABI
         mandates. *)
      Frame.with_temps frame (fun () ->
          let value = Frame.hold frame ~pointer:false in
          let store =
            if Abi_constants.is_pointer f.ty then
              Instr.int (Abi_constants.field_offset f.index)
              :: Frame.unpark frame value
              @ [ Instr.Call "lo_gc_write_barrier" ]
            else
              Frame.unpark frame value
              @ [ Instr.Store (Abi_constants.field_offset f.index) ]
          in
          Frame.park frame value (Expr.emit frame e) @ Frame.this frame @ store)
  | CallStmt c -> Expr.call frame c
  | If (c, yes, no) ->
      let inner = { control with depth = control.depth + 1 } in
      Expr.emit frame c
      @ [ Instr.If (Unit, block frame inner yes, block frame inner no) ]
  | While (c, body) ->
      (* The block is the loop's exit; inside, depth 0 repeats the loop and
         depth 1 leaves it. *)
      let inner =
        { depth = control.depth + 2; loop_exit = Some control.depth }
      in
      [
        Instr.Block
          ( Unit,
            [
              Loop
                (Expr.emit frame c @ [ Instr.Eqz; Br_if 1 ]
               @ block frame inner body @ [ Instr.Br 0 ]);
            ] );
      ]
  | Break -> (
      match control.loop_exit with
      | Some index -> branch control index
      | None -> invalid_arg "Stmt.emit: break outside a loop")
  | Return e -> Expr.emit frame e @ Frame.set_result frame @ branch control 0
  | Skip -> []

and block frame control (b : T.Stmt.block) =
  List.concat_map (emit frame control) (Liveoak_support.Nonempty.to_list b)

let block frame b = block frame body b
let stmts frame = List.concat_map (emit frame body)
