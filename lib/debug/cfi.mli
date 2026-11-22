(** GNU assembler call frame directives. The backend supplies register names and
    calls the transitions immediately after the corresponding instructions. *)

type 'reg frame = {
  register_name : 'reg -> string;
  stack_pointer : 'reg;
  frame_pointer : 'reg;
  word_size : int;
}

type state = Entry | Frame_pointer_saved | Frame_established

val start : Buffer.t -> unit
val finish : Buffer.t -> unit

val state : Buffer.t -> 'reg frame -> state -> unit
(** Entry uses SP plus one word. After saving FP, the CFA is SP plus two words.
    Once FP is installed, it is FP plus two words. [Entry] can also be used
    after tearing down the frame. *)

val define_cfa : Buffer.t -> 'reg frame -> 'reg -> int -> unit
val save : Buffer.t -> 'reg frame -> 'reg -> cfa_offset:int -> unit
val restore : Buffer.t -> 'reg frame -> 'reg -> unit
