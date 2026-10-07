module Loir = Liveoak_ir.Loir

let align n a = (n + a - 1) / a * a

let sanitize s =
  String.map
    (function ('a' .. 'z' | 'A' .. 'Z' | '0' .. '9') as c -> c | _ -> '_')
    s

let is_ptr = function
  | Loir.TPtr -> true
  | Loir.TInt | Loir.TBool | Loir.TAddr | Loir.TVoid -> false

let is_wide = function
  | Loir.TPtr | Loir.TAddr -> true
  | Loir.TInt | Loir.TBool | Loir.TVoid -> false

let label_of_string i = Printf.sprintf ".Llo_string_%d" i
let label_of_method i = Printf.sprintf ".Llo_method_name_%d" i
let class_symbol name = "lo.class." ^ name
let class_name_symbol name = "lo.class.name." ^ name
let class_ptrs_symbol name = "lo.class.ptrs." ^ name
let class_vtable_symbol name = "lo.class.vtable." ^ name
let slot_size = 8
let stack_alignment = 16
let object_header_size = 16
let descriptor_vtable_offset = 48
let shadow_header_size = 16
let shadow_count_offset = 8
let string_length_offset = object_header_size
let string_data_offset = string_length_offset + 4
let field_offset index = object_header_size + (slot_size * index)

let offset_bytes = function
  | Loir.Offset.Descriptor -> 0
  | Loir.Offset.Vtable -> descriptor_vtable_offset
  | Loir.Offset.Field index -> field_offset index
  | Loir.Offset.Slot index -> slot_size * index

let argument_registers = Register.[| Rdi; Rsi; Rdx; Rcx; R8; R9 |]
let argument_register_count = Array.length argument_registers

let caller_saved_registers =
  Register.[ Rax; Rcx; Rdx; Rsi; Rdi; R8; R9; R10; R11 ]

let callee_saved_registers = Register.[ Rbx; Rsp; Rbp; R12; R13; R14; R15 ]

(* The saved rbp and return address precede incoming stack arguments. *)
let incoming_argument_offset i =
  (2 * slot_size) + (slot_size * (i - argument_register_count))

let shadow_root_offset i = shadow_header_size + (slot_size * i)

let instance_size fields =
  align (object_header_size + (slot_size * fields)) slot_size

let method_symbol owner name = "lo.user." ^ owner ^ "." ^ name
let global_symbol name = "lo.preamble." ^ name
let runtime_symbol name = "lo_" ^ name
let output_adapter_symbol name = "lo.native." ^ runtime_symbol name
let support_literal_symbol name = ".Lnative_" ^ name
