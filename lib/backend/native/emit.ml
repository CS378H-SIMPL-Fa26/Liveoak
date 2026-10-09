module Loir = Liveoak_ir.Loir
module Live = Mir_liveness
open Register

type ctx = {
  b : Buffer.t;
  allocation : Allocation.t;
  frame : Frame.t;
  liveness : Live.t;
  method_names : string list;
  function_id : string;
  mutable next_label : int;
}

let width_of (ty : Loir.ty) = if Abi.is_wide ty then W64 else W32
let width (v : Mir.Vreg.t) = width_of v.ty

let local_label ctx name =
  let label = Printf.sprintf ".L%s_%s%d" ctx.function_id name ctx.next_label in
  ctx.next_label <- ctx.next_label + 1;
  label

let block_label ctx label =
  Printf.sprintf ".L%s_%s" ctx.function_id (Abi.sanitize label)

let x86_condition : Mir.condition -> X86.condition = function
  | Eq -> Equal
  | Ne -> Not_equal
  | Lt -> Less
  | Le -> Less_equal
  | Gt -> Greater
  | Ge -> Greater_equal

(* ------------------------------------------------------------------------ *)
(* Where values are                                                          *)

type place = In of Register.t | At of X86.Address.t

let place ctx v =
  match Allocation.location ctx.allocation v with
  | Allocation.Register r -> In r
  | Stack -> At (Frame.home ctx.frame v)

let of_place : place -> X86.Operand.t = function
  | In r -> Register r
  | At address -> Memory address

let in_register ctx v r = place ctx v = In r

(* A machine address; a spilled base is reloaded into [scratch] first. *)
let address ctx ~scratch : Mir.address -> X86.Address.t = function
  | Rip symbol -> X86.Address.rip symbol
  | Base (base, disp) -> (
      match place ctx base with
      | In r -> X86.Address.base_disp r disp
      | At home ->
          X86.load ctx.b ~width:W64 ~dst:scratch ~src:home;
          X86.Address.base_disp scratch disp)

let operand ctx ~scratch : Mir.operand -> X86.Operand.t = function
  | Reg v -> of_place (place ctx v)
  | Imm n -> Immediate n
  | Mem a -> Memory (address ctx ~scratch a)

let arithmetic ctx op ~width ~dst ~src =
  X86.arithmetic ctx.b op ~width ~dst ~src

(* The register an instruction computes into: its destination's, or [r10]
   when the destination is spilled, stored home by [settle]. *)
let accumulator ctx dst = match place ctx dst with In r -> r | At _ -> R10

let settle ctx dst register =
  match place ctx dst with
  | In _ -> ()
  | At home -> X86.store ctx.b ~width:(width dst) ~dst:home ~src:register

(* ------------------------------------------------------------------------ *)
(* Instructions                                                              *)

let x86_alu : Mir.alu -> X86.arithmetic = function
  | Add -> Add
  | Sub -> Sub
  | Imul -> Imul
  | Xor -> Xor

(* [dst = lhs op rhs] on a two-address machine. *)
let alu ctx op dst lhs rhs =
  let width = width dst in
  let acc = accumulator ctx dst in
  let to_acc src = arithmetic ctx Mov ~width ~dst:(Register acc) ~src in
  let apply src = arithmetic ctx (x86_alu op) ~width ~dst:(Register acc) ~src in
  let lhs_operand = of_place (place ctx lhs) in
  let rhs_reads_acc =
    match rhs with
    | Mir.Reg v | Mem (Base (v, _)) -> in_register ctx v acc
    | Imm _ | Mem (Rip _) -> false
  in
  (if in_register ctx lhs acc then apply (operand ctx ~scratch:R11 rhs)
   else if not rhs_reads_acc then (
     to_acc lhs_operand;
     apply (operand ctx ~scratch:R11 rhs))
   else
     match rhs with
     | Reg _ when Mir.commutes op -> apply lhs_operand
     | Reg _ when op = Sub ->
         arithmetic ctx Sub ~width ~dst:(Register acc) ~src:lhs_operand;
         X86.negate ctx.b ~width (Register acc)
     | _ ->
         arithmetic ctx Mov ~width ~dst:(Register R11)
           ~src:(operand ctx ~scratch:R11 rhs);
         to_acc lhs_operand;
         apply (Register R11));
  settle ctx dst acc

let mov ctx dst src =
  let width = width dst in
  match (place ctx dst, src) with
  | In d, Mir.Reg s when in_register ctx s d -> ()
  | In d, _ ->
      arithmetic ctx Mov ~width ~dst:(Register d)
        ~src:(operand ctx ~scratch:R11 src)
  | At home, (Reg _ | Mem _) -> (
      match operand ctx ~scratch:R11 src with
      | Register r -> X86.store ctx.b ~width ~dst:home ~src:r
      | source ->
          arithmetic ctx Mov ~width ~dst:(Register R10) ~src:source;
          X86.store ctx.b ~width ~dst:home ~src:R10)
  | At home, Imm n ->
      arithmetic ctx Mov ~width ~dst:(Memory home) ~src:(Immediate n)

let store ctx dst src ty =
  let width = width_of ty in
  let dst = X86.Operand.Memory (address ctx ~scratch:R10 dst) in
  match operand ctx ~scratch:R11 src with
  | Memory _ as source ->
      arithmetic ctx Mov ~width ~dst:(Register R11) ~src:source;
      arithmetic ctx Mov ~width ~dst ~src:(Register R11)
  | source -> arithmetic ctx Mov ~width ~dst ~src:source

let compare ctx lhs rhs =
  let width = width lhs in
  match (place ctx lhs, operand ctx ~scratch:R11 rhs) with
  | At home, (Memory _ as source) ->
      arithmetic ctx Mov ~width ~dst:(Register R10) ~src:(Memory home);
      arithmetic ctx Cmp ~width ~dst:(Register R10) ~src:source
  | lhs, source -> arithmetic ctx Cmp ~width ~dst:(of_place lhs) ~src:source

(* LiveOak division is total: x / 0 = -1, x % 0 = x, and INT_MIN / -1 =
   INT_MIN with INT_MIN % -1 = 0, where idiv would fault. *)
let divide ctx op dst lhs rhs =
  let divisor =
    match place ctx rhs with
    | In r -> r
    | At home ->
        X86.load ctx.b ~width:W32 ~dst:R10 ~src:home;
        R10
  in
  let b = ctx.b in
  arithmetic ctx Mov ~width:W32 ~dst:(Register Rax)
    ~src:(of_place (place ctx lhs));
  let nonzero = local_label ctx "div_nonzero" in
  let divide = local_label ctx "divide" in
  let done_ = local_label ctx "div_done" in
  X86.mov b ~width:W32 ~dst:R11 ~src:Rax;
  X86.test b ~width:W32 ~dst:divisor ~src:divisor;
  X86.branch b X86.Not_equal nonzero;
  (match op with
  | Mir.Quotient -> X86.immediate b ~width:W32 ~dst:Rax (-1L)
  | Remainder -> X86.mov b ~width:W32 ~dst:Rax ~src:R11);
  X86.jump b done_;
  X86.label b nonzero;
  X86.cmp_immediate b ~width:W32 ~dst:Rax (-2147483648L);
  X86.branch b X86.Not_equal divide;
  X86.cmp_immediate b ~width:W32 ~dst:divisor (-1L);
  X86.branch b X86.Not_equal divide;
  if op = Remainder then X86.xor b ~width:W32 ~dst:Rax ~src:Rax;
  X86.jump b done_;
  X86.label b divide;
  X86.cdq b ~width:W32;
  X86.idiv b ~width:W32 divisor;
  if op = Remainder then X86.mov b ~width:W32 ~dst:Rax ~src:Rdx;
  X86.label b done_;
  match place ctx dst with
  | In r -> X86.mov b ~width:W32 ~dst:r ~src:Rax
  | At home -> X86.store b ~width:W32 ~dst:home ~src:Rax

(* The actuals past the sixth, pushed right to left onto an aligned stack;
   returns the bytes to release after the call. *)
let push_stack_arguments ctx args =
  let stack = List.filteri (fun i _ -> i >= Abi.argument_register_count) args in
  let padding = List.length stack mod 2 = 1 in
  if padding then
    X86.sub_immediate ctx.b ~width:W64 ~dst:Rsp (Int64.of_int Abi.slot_size);
  List.iter
    (fun arg -> X86.push_operand ctx.b (operand ctx ~scratch:R11 arg))
    (List.rev stack);
  Abi.slot_size * (List.length stack + if padding then 1 else 0)

let source_of ctx : Mir.operand -> Parallel_move.source = function
  | Reg v -> (
      match place ctx v with In r -> Register r | At home -> Memory home)
  | Imm n -> Immediate n
  | Mem _ -> invalid_arg "native emission: a memory call argument"

let operand_width : Mir.operand -> width = function
  | Reg v -> width v
  | Imm _ | Mem _ -> W64

let register_arguments ctx args =
  List.filteri (fun i _ -> i < Abi.argument_register_count) args
  |> List.mapi (fun i arg ->
      {
        Parallel_move.dst = Abi.argument_registers.(i);
        src = source_of ctx arg;
        width = operand_width arg;
      })

let facts ctx point =
  match Live.instruction_facts ctx.liveness point with
  | Some facts -> facts
  | None -> invalid_arg "native emission: no liveness at a call"

let call ctx point ~dst ~callee ~args =
  let facts = facts ctx point in
  Safepoint.save ctx.b ctx.frame ctx.allocation ~live:facts.before;
  let cleanup = push_stack_arguments ctx args in
  let target =
    match callee with
    | Mir.Direct _ -> []
    | Indirect v ->
        [
          { Parallel_move.dst = R11; src = source_of ctx (Reg v); width = W64 };
        ]
  in
  Parallel_move.emit ctx.b ~scratch:Rax (target @ register_arguments ctx args);
  (match callee with
  | Direct symbol -> X86.call ctx.b (Abi.callee_symbol symbol)
  | Indirect _ -> X86.call_register ctx.b R11);
  if cleanup <> 0 then
    X86.add_immediate ctx.b ~width:W64 ~dst:Rsp (Int64.of_int cleanup);
  Safepoint.reload ctx.b ctx.frame ctx.allocation
    ~live:(Mir.Vreg_set.diff facts.after facts.def);
  Option.iter
    (fun (v : Mir.Vreg.t) ->
      (* A runtime bool result defines only al. *)
      if v.ty = TBool then X86.zero_extend_byte ctx.b ~dst:Rax ~src:Rax;
      match place ctx v with
      | In r -> X86.mov ctx.b ~width:(width v) ~dst:r ~src:Rax
      | At home -> X86.store ctx.b ~width:(width v) ~dst:home ~src:Rax)
    dst

let assoc_index value values =
  let rec loop i = function
    | [] -> invalid_arg "native emission: an unnamed method"
    | x :: rest -> if String.equal x value then i else loop (i + 1) rest
  in
  loop 0 values

let nullcheck ctx ptr method_name =
  let ok = local_label ctx "null_ok" in
  (match place ctx ptr with
  | In r -> X86.test ctx.b ~width:W64 ~dst:r ~src:r
  | At home ->
      arithmetic ctx Cmp ~width:W64 ~dst:(Memory home) ~src:(Immediate 0L));
  X86.branch ctx.b X86.Not_equal ok;
  X86.lea ctx.b ~dst:Rdi
    ~src:
      (X86.Address.rip
         (Abi.label_of_method (assoc_index method_name ctx.method_names)));
  X86.immediate ctx.b ~width:W32 ~dst:Rsi
    (Int64.of_int (String.length method_name));
  X86.call ctx.b (Abi.Runtime_symbol.to_string Abort_null_receiver);
  X86.ud2 ctx.b;
  X86.label ctx.b ok

let instr ctx point = function
  | Mir.Mov { dst; src } -> mov ctx dst src
  | Lea { dst; src } ->
      let acc = accumulator ctx dst in
      X86.lea ctx.b ~dst:acc ~src:(address ctx ~scratch:R11 src);
      settle ctx dst acc
  | Store { dst; src; ty } -> store ctx dst src ty
  | Alu { op; dst; lhs; rhs } -> alu ctx op dst lhs rhs
  | Imul_imm { dst; src; imm } ->
      let acc = accumulator ctx dst in
      X86.imul_immediate ctx.b ~width:(width dst) ~dst:acc
        ~src:(operand ctx ~scratch:R11 src)
        imm;
      settle ctx dst acc
  | Neg { dst; src } ->
      let acc = accumulator ctx dst in
      if not (in_register ctx src acc) then
        arithmetic ctx Mov ~width:(width dst) ~dst:(Register acc)
          ~src:(of_place (place ctx src));
      X86.negate ctx.b ~width:(width dst) (Register acc);
      settle ctx dst acc
  | Cmp { lhs; rhs } -> compare ctx lhs rhs
  | Test v -> (
      match place ctx v with
      | In r -> X86.test ctx.b ~width:(width v) ~dst:r ~src:r
      | At home ->
          arithmetic ctx Cmp ~width:(width v) ~dst:(Memory home)
            ~src:(Immediate 0L))
  | Setcc { cond; dst } ->
      let acc = accumulator ctx dst in
      X86.set ctx.b (x86_condition cond) acc;
      X86.zero_extend_byte ctx.b ~dst:acc ~src:acc;
      settle ctx dst acc
  | Div { op; dst; lhs; rhs } -> divide ctx op dst lhs rhs
  | Call { dst; callee; args } -> call ctx point ~dst ~callee ~args
  | Nullcheck { ptr; method_name } -> nullcheck ctx ptr method_name

(* ------------------------------------------------------------------------ *)
(* Block ends                                                                *)

let jump ctx ~next label =
  if next <> Some label then X86.jump ctx.b (block_label ctx label)

let terminator ctx point ~next ~epilogue ~ret = function
  | Mir.Jmp label -> jump ctx ~next label
  | Jcc { cond; if_true; if_false } ->
      if next = Some if_false then
        X86.branch ctx.b (x86_condition cond) (block_label ctx if_true)
      else if next = Some if_true then
        X86.branch ctx.b
          (x86_condition (Mir.negate cond))
          (block_label ctx if_false)
      else (
        X86.branch ctx.b (x86_condition cond) (block_label ctx if_true);
        X86.jump ctx.b (block_label ctx if_false))
  | Ret value ->
      (match (value, Frame.return_home ctx.frame) with
      | None, None -> ()
      | Some value, Some home -> (
          let width = width_of ret in
          match operand ctx ~scratch:R11 value with
          | Memory _ as source ->
              arithmetic ctx Mov ~width ~dst:(Register R10) ~src:source;
              X86.store ctx.b ~width ~dst:home ~src:R10
          | source -> arithmetic ctx Mov ~width ~dst:(Memory home) ~src:source)
      | _ -> invalid_arg "native emission: a return that does not match");
      if next <> None then X86.jump ctx.b epilogue
  | Abort { callee; args } ->
      let facts = facts ctx point in
      Safepoint.save ctx.b ctx.frame ctx.allocation ~live:facts.before;
      Parallel_move.emit ctx.b ~scratch:Rax (register_arguments ctx args);
      X86.call ctx.b callee;
      X86.ud2 ctx.b

(* ------------------------------------------------------------------------ *)
(* The function                                                              *)

(* Every parameter's incoming value into its place, before anything calls. *)
let receive_parameters ctx (f : Mir.func) =
  let incoming i : Parallel_move.source =
    if i < Abi.argument_register_count then Register Abi.argument_registers.(i)
    else Memory (X86.Address.base_disp Rbp (Abi.incoming_argument_offset i))
  in
  let homed, held =
    List.partition_map
      (fun (i, v) ->
        match place ctx v with
        | At home -> Left (incoming i, home, width v)
        | In r ->
            Right { Parallel_move.dst = r; src = incoming i; width = width v })
      (List.mapi (fun i v -> (i, v)) f.params)
  in
  List.iter
    (fun (source, home, width) ->
      match (source : Parallel_move.source) with
      | Register r -> X86.store ctx.b ~width ~dst:home ~src:r
      | Memory address ->
          X86.load ctx.b ~width ~dst:R10 ~src:address;
          X86.store ctx.b ~width ~dst:home ~src:R10
      | Immediate _ | Address _ -> assert false)
    homed;
  Parallel_move.emit ctx.b ~scratch:Rax held

let function_ b ~method_names ~ordinal (f : Mir.func) liveness allocation =
  let frame = Frame.create f liveness allocation in
  let ctx =
    {
      b;
      allocation;
      frame;
      liveness;
      method_names;
      function_id = Printf.sprintf "f%d_%s" ordinal (Abi.sanitize f.name);
      next_label = 0;
    }
  in
  let epilogue = Printf.sprintf ".L%s_epilogue" ctx.function_id in
  X86.global b f.name;
  X86.function_type b f.name;
  X86.label b f.name;
  X86.push b Rbp;
  X86.mov b ~width:W64 ~dst:Rbp ~src:Rsp;
  if Frame.size frame <> 0 then
    X86.sub_immediate b ~width:W64 ~dst:Rsp (Int64.of_int (Frame.size frame));
  List.iter
    (fun (register, slot) -> X86.store b ~width:W64 ~dst:slot ~src:register)
    (Frame.saved_registers frame);
  Option.iter
    (fun header ->
      X86.lea b ~dst:Rax ~src:header;
      X86.store_immediate b ~width:W64 ~dst:(X86.Address.base Rax) 0;
      X86.store_immediate b ~width:W32
        ~dst:(X86.Address.base_disp Rax Abi.shadow_count_offset)
        (Frame.root_count frame);
      List.iter
        (fun (_, slot) -> X86.store_immediate b ~width:W64 ~dst:slot 0)
        (Frame.roots frame))
    (Frame.shadow_frame frame);
  receive_parameters ctx f;
  Option.iter
    (fun header ->
      X86.lea b ~dst:Rdi ~src:header;
      X86.call b (Abi.Runtime_symbol.to_string Push_frame))
    (Frame.shadow_frame frame);
  let rec blocks = function
    | [] -> ()
    | (block : Mir.block) :: rest ->
        let next =
          match rest with
          | (next : Mir.block) :: _ -> Some next.label
          | [] -> None
        in
        X86.label b (block_label ctx block.label);
        List.iteri
          (fun instruction_index i ->
            instr ctx { block = block.label; instruction_index } i)
          block.instrs;
        terminator ctx
          { block = block.label; instruction_index = List.length block.instrs }
          ~next ~epilogue ~ret:f.ret block.terminator;
        blocks rest
  in
  blocks f.blocks;
  X86.label b epilogue;
  Option.iter
    (fun _ -> X86.call b (Abi.Runtime_symbol.to_string Pop_frame))
    (Frame.shadow_frame frame);
  Option.iter
    (fun home -> X86.load b ~width:(width_of f.ret) ~dst:Rax ~src:home)
    (Frame.return_home frame);
  List.iter
    (fun (register, slot) -> X86.load b ~width:W64 ~dst:register ~src:slot)
    (Frame.saved_registers frame);
  X86.leave b;
  X86.ret b;
  X86.function_size b f.name;
  X86.blank b
