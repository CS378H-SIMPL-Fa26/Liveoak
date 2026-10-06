module Register = Register
module X86 = X86
module Abi = Abi
module Allocation = Allocation
module Linear_scan = Linear_scan
module Frame = Frame
module Support = Support
module Emit = Emit

type error = { function_name : string; cause : Linear_scan.error }

let pp_error formatter error =
  Format.fprintf formatter "native allocation in %s: %a" error.function_name
    Linear_scan.pp_error error.cause

let program ?(allocate = fun func -> Linear_scan.allocate func)
    (p : Liveoak_ir.Loir.t) =
  let open Core.Result.Let_syntax in
  let%bind allocated =
    List.map
      (fun (func : Liveoak_ir.Loir.Func.t) ->
        Result.map_error
          (fun cause -> { function_name = func.name; cause })
          (allocate func))
      p.functions
    |> Core.Result.all
  in
  let p =
    {
      p with
      functions =
        List.map (fun (result : Linear_scan.allocated) -> result.func) allocated;
    }
  in
  let b = Buffer.create 16384 in
  let names = Support.method_names p in
  X86.intel_syntax b;
  Support.emit_data b p names;
  Support.emit_text b;
  List.iteri
    (fun ordinal (result : Linear_scan.allocated) ->
      Emit.emit_function b p.literals names ordinal result.func
        ~allocation:result.allocation)
    allocated;
  Support.emit_entry b;
  X86.non_executable_stack b;
  Ok (Buffer.contents b)
