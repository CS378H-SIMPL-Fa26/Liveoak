module Register = Register
module X86 = X86
module Abi = Abi
module Allocation = Allocation
module Prepared_function = Prepared_function
module Linear_scan = Linear_scan
module Frame = Frame
module Support = Support
module Emit = Emit

type error = { function_name : string; cause : Linear_scan.error }

val program :
  ?allocate:(Prepared_function.t -> (Allocation.t, Linear_scan.error) result) ->
  Liveoak_ir.Loir.t ->
  (string, error) result
(** Prepare each function once, then allocate and emit that prepared function.
    Every strategy receives a validated function with unreachable blocks pruned.
    Defaults to [Linear_scan.allocate_prepared]. *)

val pp_error : Format.formatter -> error -> unit
