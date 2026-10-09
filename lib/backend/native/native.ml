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

let pp_error formatter error =
  Format.fprintf formatter "native code generation in %s: %a"
    error.function_name Prepared_function.pp_error error.cause

let prepare (p : Liveoak_ir.Loir.t) =
  Core.Result.all
    (List.map
       (fun (func : Liveoak_ir.Loir.Func.t) ->
         Result.map_error
           (fun cause -> { function_name = func.name; cause })
           (Prepared_function.create ~literals:p.literals func))
       p.functions)

let select p = Result.map (List.map Prepared_function.func) (prepare p)

let linear_scan prepared =
  Linear_scan.allocate
    (Prepared_function.func prepared)
    (Prepared_function.liveness prepared)

let program ?(allocate = linear_scan) (p : Liveoak_ir.Loir.t) =
  Result.map
    (fun prepared ->
      let b = Buffer.create 16384 in
      let method_names =
        Support.method_names (List.map Prepared_function.func prepared)
      in
      X86.intel_syntax b;
      Support.emit_data b p method_names;
      Support.emit_text b;
      List.iteri
        (fun ordinal prepared ->
          Emit.function_ b ~method_names ~ordinal
            (Prepared_function.func prepared)
            (Prepared_function.liveness prepared)
            (allocate prepared))
        prepared;
      Support.emit_entry b;
      X86.non_executable_stack b;
      Buffer.contents b)
    (prepare p)
