val align : int -> int -> int
(** Native conventions. System V rules and LiveOak runtime layouts are separate
    contracts; stack slots are eight bytes even for 32-bit values. *)

val sanitize : string -> string
val is_ptr : Liveoak_ir.Loir.ty -> bool
val is_wide : Liveoak_ir.Loir.ty -> bool

val slot_size : int
(** System V AMD64 calling convention. *)

val stack_alignment : int
val argument_registers : Register.t array
val argument_register_count : int

val caller_saved_registers : Register.t list
(** General-purpose registers a call may clobber. The caller must preserve any
    values it needs across the call, including values in argument registers. *)

val callee_saved_registers : Register.t list
(** General-purpose registers whose incoming values the callee must preserve.
    Includes [Rsp], which must be restored on return, and [Rbp]. Both are
    reserved for stack/frame management in this backend; this list is an ABI
    classification, not a list of registers available for allocation. These
    lists cover only the general-purpose registers in [Register.t]. *)

val incoming_argument_offset : int -> int

val frame_base_offset : int
(** From [rbp] to the CFA, the frame base of debug information. *)

val object_header_size : int
(** LiveOak object and shadow-stack layouts. TPtr is traced; TAddr is not. *)

val descriptor_vtable_offset : int
val shadow_header_size : int
val shadow_count_offset : int
val shadow_root_offset : int -> int
val string_length_offset : int
val string_data_offset : int
val field_offset : int -> int
val offset_bytes : Liveoak_ir.Loir.Offset.t -> int
val instance_size : int -> int

val label_of_string : int -> string
(** Symbols shared by data emission and instruction selection. *)

val label_of_method : int -> string
val string_class_symbol : string
val class_symbol : string -> string
val class_name_symbol : string -> string
val class_ptrs_symbol : string -> string
val class_vtable_symbol : string -> string
val method_symbol : string -> string -> string
val global_symbol : string -> string

val global_cell_symbol : string -> string
(** A word holding the address of the pre-bound object, for the debugger. *)

module Runtime_symbol : sig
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

  val output_name : output -> string
  val to_string : t -> string
end

val output_adapter_symbol : Runtime_symbol.output -> string
(** Only output operations have native adapters. *)

val support_literal_symbol : string -> string
val entry_symbol : string
val start_symbol : string

module Libc_symbol : sig
  type t = Dprintf | Write

  val to_string : t -> string
end

val callee_symbol : string -> string
(** Maps LOIR direct-call symbols to their emitted ABI target. *)
