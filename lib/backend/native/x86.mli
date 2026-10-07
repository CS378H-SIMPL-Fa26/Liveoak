(** Typed emission of the x86 subset used by the native backend. Helpers
    constrain operand shapes; callers choose semantically correct widths and
    account for register clobbers. No LOIR or runtime layout knowledge lives
    here. *)
module Address : sig
  type t

  val base : Register.t -> t
  val base_disp : Register.t -> int -> t
  val rip : string -> t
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

type condition = Equal | Not_equal | Zero | Not_zero | Less | Greater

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

val add :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Register.t -> unit

val add_immediate :
  Buffer.t -> width:Register.width -> dst:Register.t -> int64 -> unit

val sub :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Register.t -> unit

val sub_immediate :
  Buffer.t -> width:Register.width -> dst:Register.t -> int64 -> unit

val imul :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Register.t -> unit

val xor :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Register.t -> unit

val xor_immediate :
  Buffer.t -> width:Register.width -> dst:Register.t -> int64 -> unit

val cmp :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Register.t -> unit

val cmp_immediate :
  Buffer.t -> width:Register.width -> dst:Register.t -> int64 -> unit

val test :
  Buffer.t -> width:Register.width -> dst:Register.t -> src:Register.t -> unit

val neg : Buffer.t -> width:Register.width -> Register.t -> unit
