module Register = Register
module X86 = X86
module Abi = Abi
module Allocation = Allocation
module Frame = Frame
module Support = Support
module Emit = Emit

(** Spill-everything x86-64 System V backend for LOIR. *)

val program : Liveoak_ir.Loir.t -> string
(** Emit GNU-compatible Intel-syntax assembly. Every LOIR local and temporary
    has a stack home; general-purpose registers are used only as scratch and for
    the System V calling convention. *)
