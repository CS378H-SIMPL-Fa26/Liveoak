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
let string_class_symbol = "LO_STRING_CLASS"
let class_symbol name = "lo.class." ^ name
let class_name_symbol name = "lo.class.name." ^ name
let class_ptrs_symbol name = "lo.class.ptrs." ^ name
let class_vtable_symbol name = "lo.class.vtable." ^ name
let slot_size = 8
let stack_alignment = 16
let frame_base_offset = 16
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
let global_cell_symbol name = "lo.preamble.cell." ^ name

module Runtime_symbol = struct
  type output = Print_int | Print_bool | Print_string | Println

  type t =
    | Runtime_init
    | Runtime_shutdown
    | Push_frame
    | Pop_frame
    | Gc_write_barrier
    | Abort_null_receiver
    | Read_int
    | Read_bool
    | Read_string
    | Eof
    | Output of output

  let output_name = function
    | Print_int -> "print_int"
    | Print_bool -> "print_bool"
    | Print_string -> "print_string"
    | Println -> "println"

  let to_string symbol =
    let name =
      match symbol with
      | Runtime_init -> "runtime_init"
      | Runtime_shutdown -> "runtime_shutdown"
      | Push_frame -> "push_frame"
      | Pop_frame -> "pop_frame"
      | Gc_write_barrier -> "gc_write_barrier"
      | Abort_null_receiver -> "abort_null_receiver"
      | Read_int -> "read_int"
      | Read_bool -> "read_bool"
      | Read_string -> "read_string"
      | Eof -> "eof"
      | Output output -> output_name output
    in
    "lo_" ^ name
end

let output_adapter_symbol output =
  "lo.native." ^ Runtime_symbol.to_string (Runtime_symbol.Output output)

let support_literal_symbol name = ".Lnative_" ^ name
let entry_symbol = "main"
let start_symbol = "lo.start"

module Libc_symbol = struct
  type t = Dprintf | Write

  let to_string = function Dprintf -> "dprintf" | Write -> "write"
end

let callee_symbol = function
  | "lo_print_int" -> output_adapter_symbol Runtime_symbol.Print_int
  | "lo_print_bool" -> output_adapter_symbol Runtime_symbol.Print_bool
  | "lo_print_string" -> output_adapter_symbol Runtime_symbol.Print_string
  | "lo_println" -> output_adapter_symbol Runtime_symbol.Println
  | symbol -> symbol
