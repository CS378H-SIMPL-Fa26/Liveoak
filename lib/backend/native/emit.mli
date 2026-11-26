(** The last rewrite: allocated machine code to x86-64 assembly.

    Each instruction is written over its virtual registers' locations. The
    two-address forms get their fixups here: [dst = lhs op rhs] copies [lhs]
    into [dst]'s register first, and when that register holds [rhs], it
    commutes, negates, or goes through a scratch register instead. A spilled
    value is a memory operand where the instruction allows one and is reloaded
    into [r10] or [r11] where it does not. Calls get their argument moves,
    alignment and safepoints; the fixed sequences their full expansion; and a
    jump to the block laid out next is dropped. *)

type debug = {
  line : int option;
      (** The line that declares the function; [None] for one the compiler makes
          up, which gets unwind rules but no rows. *)
  locals : Mir.Vreg_set.t;
      (** The source's locals, which the entry initializes before the first
          statement. *)
  until : string;  (** A label to place just past the function's code. *)
}

val function_ :
  ?debug:debug ->
  Buffer.t ->
  method_names:string list ->
  ordinal:int ->
  Mir.func ->
  Mir_liveness.t ->
  Allocation.t ->
  Frame.t
(** [method_names] index the null-receiver messages; [ordinal] makes the
    function's local labels unique. With [debug], the function's code maps to
    source lines in the line table and carries unwind rules. The result is the
    frame the code was laid out in. *)
