module Register = Register
module X86 = X86
module Abi = Abi
module Allocation = Allocation
module Prepared_function = Prepared_function
module Linear_scan = Linear_scan
module Frame = Frame
module Support = Support
module Emit = Emit
module Mir = Mir
module Tree = Tree
module Tiling = Tiling
module Catalog = Catalog
module Select = Select

type error = { function_name : string; cause : Linear_scan.error }

let pp_error formatter error =
  Format.fprintf formatter "native allocation in %s: %a" error.function_name
    Linear_scan.pp_error error.cause

let program ?(allocate = fun func -> Linear_scan.allocate_prepared func)
    (p : Liveoak_ir.Loir.t) =
  let open Core.Result.Let_syntax in
  let%bind allocated =
    List.map
      (fun (func : Liveoak_ir.Loir.Func.t) ->
        let result =
          let%bind prepared =
            Result.map_error
              (fun error -> Linear_scan.Preparation_error error)
              (Prepared_function.create func)
          in
          let%map allocation = allocate prepared in
          (prepared, allocation)
        in
        Result.map_error
          (fun cause -> { function_name = func.name; cause })
          result)
      p.functions
    |> Core.Result.all
  in
  let p =
    {
      p with
      functions =
        List.map
          (fun (prepared, _) -> Prepared_function.func prepared)
          allocated;
    }
  in
  let b = Buffer.create 16384 in
  let names = Support.method_names p in
  X86.intel_syntax b;
  Support.emit_data b p names;
  Support.emit_text b;
  List.iteri
    (fun ordinal (prepared, allocation) ->
      Emit.emit_function b p.literals names ordinal prepared ~allocation)
    allocated;
  Support.emit_entry b;
  X86.non_executable_stack b;
  Ok (Buffer.contents b)

let select (p : Liveoak_ir.Loir.t) =
  Core.Result.all
    (List.map
       (fun func ->
         Result.map
           (fun prepared ->
             Select.func ~literals:p.literals (Prepared_function.func prepared))
           (Prepared_function.create func))
       p.functions)
