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

val select : Liveoak_ir.Loir.t -> (Mir.func list, error) result
(** Every function's machine code before register allocation. *)

val program :
  ?allocate:(Prepared_function.t -> Allocation.t) ->
  Liveoak_ir.Loir.t ->
  (string, error) result
(** Allocates with [allocate], linear scan by default; every strategy receives
    the same prepared function. *)

val pp_error : Format.formatter -> error -> unit
