module Loir = Liveoak_ir.Loir

module Vreg = struct
  type t = { id : int; ty : Loir.ty; name : string }

  let compare a b = Int.compare a.id b.id
  let equal a b = a.id = b.id
end

module Vreg_set = Set.Make (Vreg)
module Vreg_map = Map.Make (Vreg)

type address = Base of Vreg.t * int | Rip of string
type operand = Reg of Vreg.t | Imm of int64 | Mem of address
type condition = Eq | Ne | Lt | Le | Gt | Ge

let negate = function
  | Eq -> Ne
  | Ne -> Eq
  | Lt -> Ge
  | Le -> Gt
  | Gt -> Le
  | Ge -> Lt

let swap = function
  | Eq -> Eq
  | Ne -> Ne
  | Lt -> Gt
  | Le -> Ge
  | Gt -> Lt
  | Ge -> Le

type alu = Add | Sub | Imul | Xor

let commutes = function Add | Imul | Xor -> true | Sub -> false

type division = Quotient | Remainder
type callee = Direct of string | Indirect of Vreg.t

type instr =
  | Mov of { dst : Vreg.t; src : operand }
  | Lea of { dst : Vreg.t; src : address }
  | Store of { dst : address; src : operand; ty : Loir.ty }
  | Alu of { op : alu; dst : Vreg.t; lhs : Vreg.t; rhs : operand }
  | Imul_imm of { dst : Vreg.t; src : operand; imm : int64 }
  | Neg of { dst : Vreg.t; src : Vreg.t }
  | Cmp of { lhs : Vreg.t; rhs : operand }
  | Test of Vreg.t
  | Setcc of { cond : condition; dst : Vreg.t }
  | Div of { op : division; dst : Vreg.t; lhs : Vreg.t; rhs : Vreg.t }
  | Call of { dst : Vreg.t option; callee : callee; args : operand list }
  | Source_line of int
  | Nullcheck of { ptr : Vreg.t; method_name : string }

type terminator =
  | Jmp of Loir.label
  | Jcc of { cond : condition; if_true : Loir.label; if_false : Loir.label }
  | Ret of { value : operand option; keep : Vreg.t list }
  | Abort of { callee : string; args : operand list; keep : Vreg.t list }

type block = {
  label : Loir.label;
  instrs : instr list;
  terminator : terminator;
}

type func = {
  name : string;
  params : Vreg.t list;
  vregs : Vreg.t list;
  ret : Loir.ty;
  blocks : block list;
}

let address_uses = function
  | Base (base, _) -> Vreg_set.singleton base
  | Rip _ -> Vreg_set.empty

let operand_uses = function
  | Reg v -> Vreg_set.singleton v
  | Imm _ -> Vreg_set.empty
  | Mem address -> address_uses address

let operands_uses operands =
  List.fold_left
    (fun uses operand -> Vreg_set.union uses (operand_uses operand))
    Vreg_set.empty operands

let one = Vreg_set.singleton
let none = Vreg_set.empty

let use_def = function
  | Mov { dst; src } -> (operand_uses src, one dst)
  | Lea { dst; src } -> (address_uses src, one dst)
  | Store { dst; src; _ } ->
      (Vreg_set.union (address_uses dst) (operand_uses src), none)
  | Alu { dst; lhs; rhs; _ } -> (Vreg_set.add lhs (operand_uses rhs), one dst)
  | Imul_imm { dst; src; _ } -> (operand_uses src, one dst)
  | Neg { dst; src } -> (one src, one dst)
  | Cmp { lhs; rhs } -> (Vreg_set.add lhs (operand_uses rhs), none)
  | Test v -> (one v, none)
  | Setcc { dst; _ } -> (none, one dst)
  | Div { dst; lhs; rhs; _ } -> (Vreg_set.of_list [ lhs; rhs ], one dst)
  | Call { dst; callee; args } ->
      let callee = match callee with Direct _ -> none | Indirect v -> one v in
      ( Vreg_set.union callee (operands_uses args),
        Option.fold ~none ~some:one dst )
  | Source_line _ -> (none, none)
  | Nullcheck { ptr; _ } -> (one ptr, none)

let terminator_uses = function
  | Jmp _ | Jcc _ -> none
  | Ret { value; keep } ->
      Vreg_set.union (Vreg_set.of_list keep)
        (Option.fold ~none ~some:operand_uses value)
  | Abort { args; keep; _ } ->
      Vreg_set.union (Vreg_set.of_list keep) (operands_uses args)

let successors = function
  | Jmp label -> [ label ]
  | Jcc { if_true; if_false; _ } -> [ if_true; if_false ]
  | Ret _ | Abort _ -> []

(* ------------------------------------------------------------------------ *)
(* Printing, in Intel order with virtual registers                           *)

let string_of_ty : Loir.ty -> string = function
  | TInt -> "int"
  | TBool -> "bool"
  | TPtr -> "ptr"
  | TAddr -> "addr"
  | TVoid -> "void"

let string_of_condition = function
  | Eq -> "e"
  | Ne -> "ne"
  | Lt -> "l"
  | Le -> "le"
  | Gt -> "g"
  | Ge -> "ge"

let string_of_alu = function
  | Add -> "add"
  | Sub -> "sub"
  | Imul -> "imul"
  | Xor -> "xor"

let pp_vreg ppf (v : Vreg.t) = Format.fprintf ppf "%%%s.%d" v.name v.id

let pp_address ppf = function
  | Base (base, 0) -> Format.fprintf ppf "[%a]" pp_vreg base
  | Base (base, disp) -> Format.fprintf ppf "[%a%+d]" pp_vreg base disp
  | Rip symbol -> Format.fprintf ppf "[rip+%s]" symbol

let pp_operand ppf = function
  | Reg v -> pp_vreg ppf v
  | Imm n -> Format.fprintf ppf "%Ld" n
  | Mem address -> pp_address ppf address

let pp_instr ppf = function
  | Mov { dst; src } ->
      Format.fprintf ppf "mov %a, %a" pp_vreg dst pp_operand src
  | Lea { dst; src } ->
      Format.fprintf ppf "lea %a, %a" pp_vreg dst pp_address src
  | Store { dst; src; ty } ->
      Format.fprintf ppf "mov %s %a, %a" (string_of_ty ty) pp_address dst
        pp_operand src
  | Alu { op; dst; lhs; rhs } ->
      Format.fprintf ppf "%s %a, %a, %a" (string_of_alu op) pp_vreg dst pp_vreg
        lhs pp_operand rhs
  | Imul_imm { dst; src; imm } ->
      Format.fprintf ppf "imul %a, %a, %Ld" pp_vreg dst pp_operand src imm
  | Neg { dst; src } -> Format.fprintf ppf "neg %a, %a" pp_vreg dst pp_vreg src
  | Cmp { lhs; rhs } ->
      Format.fprintf ppf "cmp %a, %a" pp_vreg lhs pp_operand rhs
  | Test v -> Format.fprintf ppf "test %a" pp_vreg v
  | Setcc { cond; dst } ->
      Format.fprintf ppf "set%s %a" (string_of_condition cond) pp_vreg dst
  | Div { op; dst; lhs; rhs } ->
      Format.fprintf ppf "%s %a, %a, %a"
        (match op with Quotient -> "div" | Remainder -> "rem")
        pp_vreg dst pp_vreg lhs pp_vreg rhs
  | Call { dst; callee; args } ->
      Option.iter (Format.fprintf ppf "%a = " pp_vreg) dst;
      (match callee with
      | Direct symbol -> Format.fprintf ppf "call %s" symbol
      | Indirect v -> Format.fprintf ppf "call %a" pp_vreg v);
      List.iter (Format.fprintf ppf ", %a" pp_operand) args
  | Source_line line -> Format.fprintf ppf "(source_line %d)" line
  | Nullcheck { ptr; method_name } ->
      Format.fprintf ppf "nullcheck %a, %S" pp_vreg ptr method_name

let pp_keep ppf = function
  | [] -> ()
  | keep ->
      Format.fprintf ppf " keep %a"
        (Format.pp_print_list
           ~pp_sep:(fun ppf () -> Format.fprintf ppf ", ")
           pp_vreg)
        keep

let pp_terminator ppf = function
  | Jmp label -> Format.fprintf ppf "jmp %s" label
  | Jcc { cond; if_true; if_false } ->
      Format.fprintf ppf "j%s %s else %s" (string_of_condition cond) if_true
        if_false
  | Ret { value; keep } ->
      Format.fprintf ppf "ret";
      Option.iter (Format.fprintf ppf " %a" pp_operand) value;
      pp_keep ppf keep
  | Abort { callee; args; keep } ->
      Format.fprintf ppf "abort %s" callee;
      List.iter (Format.fprintf ppf ", %a" pp_operand) args;
      pp_keep ppf keep

let pp_func ppf f =
  Format.fprintf ppf "@[<v>func %s(%a) -> %s {" f.name
    (Format.pp_print_list
       ~pp_sep:(fun ppf () -> Format.fprintf ppf ", ")
       pp_vreg)
    f.params (string_of_ty f.ret);
  List.iter
    (fun block ->
      Format.fprintf ppf "@,%s:" block.label;
      List.iter (Format.fprintf ppf "@,  %a" pp_instr) block.instrs;
      Format.fprintf ppf "@,  %a" pp_terminator block.terminator)
    f.blocks;
  Format.fprintf ppf "@,}@]"
