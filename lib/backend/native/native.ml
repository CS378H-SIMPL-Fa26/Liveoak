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
type selected = Liveoak_ir.Loir.t * Prepared_function.t list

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

let linear_scan prepared =
  Linear_scan.allocate
    (Prepared_function.func prepared)
    (Prepared_function.liveness prepared)

let assemble ~allocate (p : Liveoak_ir.Loir.t) prepared =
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
  Support.emit_entry b p;
  X86.non_executable_stack b;
  Buffer.contents b

let program ?(allocate = linear_scan) (p : Liveoak_ir.Loir.t) =
  Result.map (assemble ~allocate p) (prepare p)

let pp_selected formatter ((_, prepared) : selected) =
  List.iter
    (fun prepared ->
      Format.fprintf formatter "%a@.@." Mir.pp_func
        (Prepared_function.func prepared))
    prepared

(* Every failure from here on is a compiler bug: lowering built a broken
   graph, or a later stage broke an invariant of its own. *)
let select_pass : (Liveoak_ir.Loir.t, selected) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"select"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:pp_selected
    ~pp_in:Liveoak_ir.Loir_print.pp (fun p ->
      match prepare p with
      | Ok prepared -> (p, prepared)
      | Error error ->
          Liveoak_support.Diag.errorf ~code:E_INTERNAL "%a" pp_error error)

let x86_pass : (selected, string) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"x86"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:Format.pp_print_string
    ~pp_in:pp_selected (fun (p, prepared) ->
      assemble ~allocate:linear_scan p prepared)
