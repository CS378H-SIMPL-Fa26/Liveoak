module Loir = Liveoak_ir.Loir
module I = Loir.Instr
module O = Loir.Operand

(* The function's virtual registers: LOIR's by name, the tiles' fresh. *)
type registers = {
  mutable next : int;
  mutable all : Mir.Vreg.t list;
  vars : (string, Mir.Vreg.t) Hashtbl.t;
  temps : (string, Mir.Vreg.t) Hashtbl.t;
  ty_of_var : string -> Loir.ty;
  ty_of_temp : string -> Loir.ty;
}

let make registers ty name =
  let v = { Mir.Vreg.id = registers.next; ty; name } in
  registers.next <- registers.next + 1;
  registers.all <- v :: registers.all;
  v

let named registers table ty_of name =
  match Hashtbl.find_opt table name with
  | Some v -> v
  | None ->
      let v = make registers (ty_of name) name in
      Hashtbl.replace table name v;
      v

let var registers = named registers registers.vars registers.ty_of_var
let temp registers = named registers registers.temps registers.ty_of_temp

let vreg_of_leaf registers (leaf : Tree.leaf) _ =
  match leaf with
  | Var name -> var registers name
  | Temp name -> temp registers name
  | Num _ | Global _ | Str _ ->
      invalid_arg "instruction selection: a constant has no register"

let symbol_of_operand ~literals = function
  | O.Global symbol -> symbol
  | Str bytes ->
      let rec index i = function
        | [] -> invalid_arg "instruction selection: an unpooled literal"
        | x :: rest -> if String.equal x bytes then i else index (i + 1) rest
      in
      Abi.label_of_string (index 0 literals)
  | _ -> invalid_arg "instruction selection: not a symbol"

let symbol_of_leaf ~literals : Tree.leaf -> string = function
  | Global symbol -> symbol_of_operand ~literals (O.Global symbol)
  | Str bytes -> symbol_of_operand ~literals (O.Str bytes)
  | Var _ | Temp _ | Num _ -> invalid_arg "instruction selection: not a symbol"

(* One block's code, gathered in order. *)
type block_code = {
  mutable instrs_rev : Mir.instr list;
  mutable terminator : Mir.terminator option;
}

let block_env ~literals registers code ~target : Tiling.env =
  {
    emit = (fun instr -> code.instrs_rev <- instr :: code.instrs_rev);
    result =
      (fun ty ->
        match target with Some v -> v | None -> make registers ty "t");
    vreg_of_leaf = vreg_of_leaf registers;
    symbol_of_leaf = symbol_of_leaf ~literals;
    finish = (fun terminator -> code.terminator <- Some terminator);
  }

let tile ~literals registers code ?target tree nt =
  Tiling.select ~catalog:Catalog.rules
    ~env:(block_env ~literals registers code)
    ?target tree nt

(* A LOIR operand of a fixed sequence, which takes registers and immediates. *)
let operand ~literals registers code = function
  | O.Var name -> Mir.Reg (var registers name)
  | Temp name -> Reg (temp registers name)
  | Int n -> Imm (Int64.of_int32 n)
  | Bool b -> Imm (if b then 1L else 0L)
  | Null -> Imm 0L
  | (Global _ | Str _) as symbolic ->
      let dst = make registers TPtr "address" in
      code.instrs_rev <-
        Lea { dst; src = Rip (symbol_of_operand ~literals symbolic) }
        :: code.instrs_rev;
      Reg dst

let in_register ~literals registers code operand' =
  match operand ~literals registers code operand' with
  | Mir.Reg v -> v
  | (Imm _ | Mem _) as src ->
      let dst = make registers TPtr "value" in
      code.instrs_rev <- Mov { dst; src } :: code.instrs_rev;
      dst

let fixed ~literals registers code instr =
  let operand = operand ~literals registers code in
  let emit instr = code.instrs_rev <- instr :: code.instrs_rev in
  match instr with
  | I.Call { dest; callee; args } ->
      emit
        (Call
           {
             dst = Option.map (temp registers) dest;
             callee = Direct callee;
             args = List.map operand args;
           })
  | Call_indirect { dest; callee; args; _ } ->
      let callee = in_register ~literals registers code callee in
      emit
        (Call
           {
             dst = Option.map (temp registers) dest;
             callee = Indirect callee;
             args = List.map operand args;
           })
  | Gc_write_barrier { base; offset; value } ->
      emit
        (Call
           {
             dst = None;
             callee =
               Direct
                 (Abi.Runtime_symbol.to_string
                    Abi.Runtime_symbol.Gc_write_barrier);
             args =
               [
                 operand base;
                 Imm (Int64.of_int (Abi.offset_bytes offset));
                 operand value;
               ];
           })
  (* The receiver of the running method or constructor is never null. *)
  | Nullcheck { ptr = Var "this"; _ } -> ()
  | Nullcheck { ptr; method_name } ->
      emit
        (Nullcheck
           { ptr = in_register ~literals registers code ptr; method_name })
  | Source_line line -> emit (Mir.Source_line line)
  | Binary _ | Unary _ | Copy _ | Load _ | Store _ | Keep_alive _ ->
      invalid_arg "instruction selection: a tree instruction left unfolded"

let block ~literals registers (tree_block : Tree.block) : Mir.block =
  let code = { instrs_rev = []; terminator = None } in
  let tile = tile ~literals registers code in
  List.iter
    (function
      | Tree.Fixed instr -> fixed ~literals registers code instr
      | Tree (Node { op = Move dest; kids = [ value ]; _ }) -> (
          let target =
            match dest with
            | To_var name -> var registers name
            | To_temp name -> temp registers name
          in
          match tile ~target value Reg with
          | Reg_value v when Mir.Vreg.equal v target -> ()
          | Reg_value v ->
              code.instrs_rev <-
                Mov { dst = target; src = Reg v } :: code.instrs_rev
          | _ -> invalid_arg "instruction selection: a move without a value")
      | Tree tree -> ignore (tile tree Stmt))
    tree_block.statements;
  (match tree_block.exit with
  | Exit_tree tree -> ignore (tile tree Stmt)
  | Jump label -> code.terminator <- Some (Jmp label)
  | Abort { callee; args } ->
      let args = List.map (operand ~literals registers code) args in
      code.terminator <- Some (Abort { callee; args }));
  {
    label = tree_block.label;
    instrs = List.rev code.instrs_rev;
    terminator =
      (match code.terminator with
      | Some terminator -> terminator
      | None -> invalid_arg "instruction selection: a block without an exit");
  }

let lookup bindings name =
  match List.assoc_opt name bindings with
  | Some ty -> ty
  | None -> invalid_arg ("instruction selection: undeclared " ^ name)

let func ~literals (f : Loir.Func.t) =
  if Option.is_some f.generator then
    Liveoak_support.Diag.errorf ~code:E_INTERNAL
      "native: the generator pass has not run on %s" f.name;
  let registers =
    {
      next = 0;
      all = [];
      vars = Hashtbl.create 16;
      temps = Hashtbl.create 64;
      ty_of_var = lookup (f.params @ f.locals);
      ty_of_temp = lookup f.temps;
    }
  in
  let params = List.map (fun (name, _) -> var registers name) f.params in
  let blocks = List.map (block ~literals registers) (Tree.build f) in
  let kept =
    List.fold_left
      (fun kept (b : Loir.Block.t) ->
        List.fold_left
          (fun kept -> function
            | Loir.Instr.Keep_alive vars ->
                List.fold_left
                  (fun kept name -> Mir.Vreg_set.add (var registers name) kept)
                  kept vars
            | _ -> kept)
          kept b.instrs)
      Mir.Vreg_set.empty f.blocks
  in
  let variables =
    match f.source with
    | None -> []
    | Some source ->
        List.filter_map
          (fun (v : Loir.Source.var) ->
            Option.map
              (fun vreg -> (v.name, vreg))
              (Hashtbl.find_opt registers.vars v.name))
          source.vars
  in
  ( ({
       name = f.name;
       params;
       vregs = List.rev registers.all;
       ret = f.ret;
       blocks;
       kept;
     }
      : Mir.func),
    variables )
