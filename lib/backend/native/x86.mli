(** Typed emission of the x86 subset used by the native backend. Helpers
    constrain operand shapes; callers choose semantically correct widths and
    account for register clobbers. No LOIR or runtime layout knowledge lives
    here. *)
module Address : sig
  type t

  val base : Register.t -> t
  val base_disp : Register.t -> int -> t
  val rip : string -> t
  val frame_offset : t -> int
  val to_string : t -> string
end

val load :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Address.t -> unit

val store :
  Buffer.t -> width:Register.width -> dst:Address.t -> src:Register.t -> unit

val store_immediate :
  Buffer.t -> width:Register.width -> dst:Address.t -> int -> unit

val mov :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Register.t -> unit

val immediate :
  Buffer.t -> width:Register.width -> dst:Register.t -> int64 -> unit

val lea : Buffer.t -> dst:Register.t -> src:Address.t -> unit
val zero_extend_byte : Buffer.t -> dst:Register.t -> src:Register.t -> unit

type condition =
  | Equal
  | Not_equal
  | Zero
  | Not_zero
  | Less
  | Less_equal
  | Greater
  | Greater_equal

val set : Buffer.t -> condition -> Register.t -> unit
val branch : Buffer.t -> condition -> string -> unit
val jump : Buffer.t -> string -> unit
val call : Buffer.t -> string -> unit
val call_register : Buffer.t -> Register.t -> unit
val push : Buffer.t -> Register.t -> unit

(* Signed-division setup and division. [W32] emits [cdq]/[idiv r32]; [W64]
   emits [cqo]/[idiv r64]. Other widths are rejected. *)
val idiv : Buffer.t -> width:Register.width -> Register.t -> unit
val cdq : Buffer.t -> width:Register.width -> unit
val leave : Buffer.t -> unit
val ret : Buffer.t -> unit
val ud2 : Buffer.t -> unit
val text : Buffer.t -> unit
val intel_syntax : Buffer.t -> unit
val non_executable_stack : Buffer.t -> unit

val source_file : Buffer.t -> directory:string -> string -> unit
(** DWARF 5 file zero names the primary source and its directory. *)

val source_line : ?prologue_end:bool -> Buffer.t -> int -> unit
(** The code from here on is a statement of this line in the primary file. With
    [prologue_end], it is where a breakpoint on the function stops. *)

val function_line : Buffer.t -> int -> unit
(** The function's entry, on its declaring line but not a statement. *)

val cfi_start : Buffer.t -> unit
val cfi_end : Buffer.t -> unit

val enter_frame : unwind:bool -> Buffer.t -> unit
(** [push rbp; mov rbp, rsp]. With [unwind], the CFA rules for each step, after
    which the frame pointer describes the frame for the rest of the function.
    The epilogue gets no rules: a debugger never stops inside it. *)

val blank : Buffer.t -> unit
val label : Buffer.t -> string -> unit
val global : Buffer.t -> string -> unit
val function_type : Buffer.t -> string -> unit
val function_size : Buffer.t -> string -> unit
val section : Buffer.t -> string -> unit
val quad_symbol : Buffer.t -> string -> unit
val bytes : Buffer.t -> string -> unit
val align : Buffer.t -> int -> unit
val long : Buffer.t -> int -> unit
val zero : Buffer.t -> int -> unit
val quad : Buffer.t -> int64 -> unit

val add_immediate :
  Buffer.t -> width:Register.width -> dst:Register.t -> int64 -> unit

val sub_immediate :
  Buffer.t -> width:Register.width -> dst:Register.t -> int64 -> unit

val xor :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Register.t -> unit

val cmp_immediate :
  Buffer.t -> width:Register.width -> dst:Register.t -> int64 -> unit

val test :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Register.t -> unit

(** {1 Instructions over general operands} *)

module Operand : sig
  type t = Register of Register.t | Immediate of int64 | Memory of Address.t
end

type arithmetic = Add | Sub | Imul | Xor | Cmp | Mov

val arithmetic :
  Buffer.t ->
  arithmetic ->
  width:Register.width ->
  dst:Operand.t ->
  src:Operand.t ->
  unit
(** [op dst, src]. Rejects an immediate destination, two memory operands, and an
    [imul] that does not write a register. *)

val imul_immediate :
  Buffer.t ->
  width:Register.width ->
  dst:Register.t ->
  src:Operand.t ->
  int64 ->
  unit
(** The three-operand [imul dst, src, imm]. *)

val negate : Buffer.t -> width:Register.width -> Operand.t -> unit
val push_operand : Buffer.t -> Operand.t -> unit
