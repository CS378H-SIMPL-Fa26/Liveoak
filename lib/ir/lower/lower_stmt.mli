(** Lowering statements. A statement produces no value; it emits into the open
    block and may close it, which is what [Loir_builder.is_open] then reports.

    [loop_exit] is where a [break] jumps: [None] outside any loop, and the
    enclosing loop's exit block within one. *)

val mark :
  debug:bool ->
  Loir_builder.t ->
  Liveoak_support.Loc.t ->
  (Loir_builder.t, Lower_error.t) result

val lower_list :
  debug:bool ->
  Loir_builder.t ->
  Loir.label option ->
  Dast.Stmt.t list ->
  (Loir_builder.t, Lower_error.t) result
(** Statements after one that terminated the block are unreachable and are not
    lowered. *)

val block :
  debug:bool ->
  Loir_builder.t ->
  Loir.label option ->
  Dast.Stmt.t Liveoak_support.Nonempty.t ->
  (Loir_builder.t, Lower_error.t) result
