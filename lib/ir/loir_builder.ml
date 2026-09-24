open Loir
open Operand
open Instr

type open_block = {
  label : label;
  hint : string option;
  mutable instrs_rev : Instr.t list;
}

type builder = {
  layout : Layout.t;
  mutable next_temp : int;
  mutable next_local : int;
  mutable next_label : int;
  mutable temps_rev : (temp * ty) list;
  mutable locals_rev : (var * ty) list;
  mutable blocks_rev : Block.t list;
  mutable current : open_block option;
}

let invariant message = failwith ("LOIR lowering invariant: " ^ message)

type block_ref = { label : label; hint : string }

let fresh_block builder hint =
  let label = ".L" ^ string_of_int builder.next_label in
  builder.next_label <- builder.next_label + 1;
  { label; hint }

let start_block builder block =
  if Option.is_some builder.current then
    invariant "started an overlapping block";
  builder.current <-
    Some { label = block.label; hint = Some block.hint; instrs_rev = [] }

let make_builder layout entry =
  let builder =
    {
      layout;
      next_temp = 0;
      next_local = 0;
      next_label = 0;
      temps_rev = [];
      locals_rev = [];
      blocks_rev = [];
      current = None;
    }
  in
  start_block builder { label = entry; hint = "entry" };
  builder

let emit builder instr =
  match builder.current with
  | Some block -> block.instrs_rev <- instr :: block.instrs_rev
  | None -> invariant "emitted an instruction after a terminator"

let terminate builder terminator =
  match builder.current with
  | None -> invariant "terminated a closed block"
  | Some block ->
      let finished : Block.t =
        {
          label = block.label;
          hint = block.hint;
          instrs = List.rev block.instrs_rev;
          terminator;
        }
      in
      builder.blocks_rev <- finished :: builder.blocks_rev;
      builder.current <- None

let fresh_temp builder ty =
  let temp = "t" ^ string_of_int builder.next_temp in
  builder.next_temp <- builder.next_temp + 1;
  builder.temps_rev <- (temp, ty) :: builder.temps_rev;
  temp

let fresh_local builder ty =
  let local = "$join" ^ string_of_int builder.next_local in
  builder.next_local <- builder.next_local + 1;
  builder.locals_rev <- (local, ty) :: builder.locals_rev;
  local

let value_call builder ty callee args =
  let dest = fresh_temp builder ty in
  emit builder (Call { dest = Some dest; callee; args });
  Temp dest

let void_call builder callee args =
  emit builder (Call { dest = None; callee; args })
