(** Incremental construction of one LOIR function.

    A builder holds the state threaded through lowering: the fresh-name
    counters, the declarations and blocks accumulated so far, and the block
    currently being filled. Every operation returns a new builder; nothing is
    mutated. *)

type t

type block_ref = { label : Loir.label; hint : string }
(** A label made by [fresh_block], carrying the hint its finished block will
    take, so that the block can be opened later without tracking the hint
    alongside it. *)

val lower_ty : Liveoak_frontend.Ty.t -> Loir.ty
(** A source type as the IR sees it. Lowering needs this everywhere it makes a
    temporary or a local, which is why it sits here. *)

val source_ty : Liveoak_frontend.Ty.t -> Loir.Source.ty
(** A declared type as debug information describes it; nothing is declared null
    or void. *)

val create : ?entry_label:Loir.label -> Layout.t -> name:Loir.symbol -> t
(** A builder for the function [name], with the entry block open under
    [entry_label], or under [name] itself when that is not given. A generator
    body is labelled so that the generator pass can branch to it. *)

val layout : t -> Layout.t
(** The layout the function is being built against. *)

val is_open : t -> bool
(** Whether a block is open. This is [false] between a terminator and the next
    [start_block]: the code in that gap is unreachable. *)

val fresh_temp : t -> Loir.ty -> t * Loir.temp
val fresh_local : t -> Loir.ty -> t * Loir.var
val fresh_block : t -> string -> t * block_ref

val start_block : t -> block_ref -> (t, Lower_error.t) result
(** Opens [block_ref], or [Block_overlap] if a block is already open. *)

val emit : t -> Loir.Instr.t -> (t, Lower_error.t) result
(** Appends to the open block, or [Emit_after_terminator] if none is open. *)

val terminate : t -> Loir.Terminator.t -> (t, Lower_error.t) result
(** Closes the open block with [terminator], or [Terminate_closed_block] if none
    is open. *)

val finish :
  t ->
  params:(Loir.var * Loir.ty) list ->
  locals:(Loir.var * Loir.ty) list ->
  ret:Loir.ty ->
  source:Loir.Source.func option ->
  generator:Loir.Generator.t option ->
  (Loir.Func.t, Lower_error.t) result
(** The finished function, with [locals] extended by those [fresh_local] made,
    or [Unfinished_block] if a block is still open. *)

val fresh_blocks :
  t -> string -> string -> string -> t * block_ref * block_ref * block_ref
(** Three labels in one go, in the order given. Every construct that branches
    needs exactly three — an [if] wants true/false/join, a [while] wants
    condition/body/exit — and they have to be minted before the test can branch
    to them, which is why this is separate from opening them. *)
