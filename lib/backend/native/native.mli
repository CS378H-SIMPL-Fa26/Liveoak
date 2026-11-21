(** The x86-64 back end: instruction selection by maximal munch over trees
    regrown from LOIR, linear-scan allocation over the selected code, and a
    final rewrite to assembly. *)

module Register = Register
module X86 = X86
module Abi = Abi
module Mir = Mir
module Tree = Tree
module Tiling = Tiling
module Catalog = Catalog
module Select = Select
module Mir_liveness = Mir_liveness
module Prepared_function = Prepared_function
module Allocation = Allocation
module Linear_scan = Linear_scan
module Frame = Frame
module Parallel_move = Parallel_move
module Support = Support
module Emit = Emit

type error = { function_name : string; cause : Prepared_function.error }

type debug
(** What a debug build knows of its source: the file's name, and the directory
    that name is relative to. *)

val debug :
  file:string ->
  directory:string ->
  Liveoak_ir.Dast.t * Liveoak_ir.Layout.t ->
  debug

type selected = Liveoak_ir.Loir.t * Prepared_function.t list
(** The program alongside every function's machine code before register
    allocation. *)

val program :
  ?allocate:(Prepared_function.t -> Allocation.t) ->
  ?debug:debug ->
  Liveoak_ir.Loir.t ->
  (string, error) result
(** Allocates with [allocate]; every strategy receives the same prepared
    function. With [debug], each function the source declares maps its code to
    the declaring line, and the assembler builds DWARF line information from
    that. [allocate] defaults to linear scan, or with [debug] to keeping every
    value in its stack home, so each variable has one location for the whole
    function. Pass [p] through [Loir_keep_named] for a debug build so the
    variables the source names stay live until their function leaves. *)

val pp_error : Format.formatter -> error -> unit

val pp_selected : Format.formatter -> selected -> unit
(** Every function's machine code, each followed by a blank line. *)

val select_pass : (Liveoak_ir.Loir.t, selected) Liveoak_support.Pass.t
(** Prepares every function, as [program] does; a failure is reported as
    [E_INTERNAL]. *)

val x86_pass : debug option -> (selected, string) Liveoak_support.Pass.t
(** Allocates by [program]'s default and emits the assembly. *)
