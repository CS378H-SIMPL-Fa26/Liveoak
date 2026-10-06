module Register = Register
module X86 = X86
module Abi = Abi
module Allocation = Allocation
module Linear_scan = Linear_scan
module Frame = Frame
module Support = Support
module Emit = Emit

type error = { function_name : string; cause : Linear_scan.error }

val program :
  ?allocate:
    (Liveoak_ir.Loir.Func.t ->
    (Linear_scan.allocated, Linear_scan.error) result) ->
  Liveoak_ir.Loir.t ->
  (string, error) result
(** Defaults to linear scan; emits each allocator-returned function. *)

val pp_error : Format.formatter -> error -> unit
