module Register = Register
module X86 = X86
module Abi = Abi
module Allocation = Allocation
module Frame = Frame
module Support = Support
module Emit = Emit

let program (p : Liveoak_ir.Loir.t) =
  let b = Buffer.create 16384 in
  let names = Support.method_names p in
  X86.intel_syntax b;
  Support.emit_data b p names;
  Support.emit_text b;
  List.iteri (Emit.emit_function b p.literals names) p.functions;
  Support.emit_entry b;
  X86.non_executable_stack b;
  Buffer.contents b
