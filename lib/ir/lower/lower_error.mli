(** The ways lowering can fail.

    None of these can arise from a program that type checks: each reports either
    a misuse of [Loir_builder]'s protocol, which is a bug in lowering itself, or
    a guarantee an earlier pass was supposed to have established. They are
    values rather than exceptions so that the type names every case. *)

type t =
  | Block_overlap
  | Emit_after_terminator
  | Terminate_closed_block
  | Unfinished_block  (** The four above are builder-protocol misuses. *)
  | Void_call_in_expression
  | Downcast_to_non_class
  | Void_variable
  | Break_outside_loop
  | Non_void_fall_through
  | Unknown_preamble_method
      (** The six above are broken typechecker guarantees. *)

val to_string : t -> string
