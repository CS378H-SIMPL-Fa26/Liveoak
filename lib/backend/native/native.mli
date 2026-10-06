module Register = Register
module X86 = X86
module Abi = Abi
module Allocation = Allocation
module Frame = Frame
module Support = Support
module Emit = Emit

val program :
  ?allocate:(Liveoak_ir.Loir.Func.t -> Allocation.t) ->
  Liveoak_ir.Loir.t ->
  string
(** Defaults to spill-everything. Custom allocations must have valid lifetimes.
*)
