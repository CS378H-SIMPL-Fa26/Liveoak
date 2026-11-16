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
type debug = { file : string; directory : string }

let pp_error formatter error =
  Format.fprintf formatter "native code generation in %s: %a"
    error.function_name Prepared_function.pp_error error.cause

let prepare ~debug (p : Liveoak_ir.Loir.t) =
  Core.Result.all
    (List.map
       (fun (func : Liveoak_ir.Loir.Func.t) ->
         Result.map_error
           (fun cause -> { function_name = func.name; cause })
           (Prepared_function.create ~keep_named:(Option.is_some debug)
              ~literals:p.literals func))
       p.functions)

let linear_scan prepared =
  Linear_scan.allocate
    (Prepared_function.func prepared)
    (Prepared_function.liveness prepared)

(* A debug build keeps every value in its stack home, so each variable has one
   location for the whole function. *)
let default_allocation debug =
  match debug with
  | Some _ ->
      fun prepared ->
        Allocation.spill_everything (Prepared_function.func prepared)
  | None -> linear_scan

let assemble ~allocate ~debug (p : Liveoak_ir.Loir.t) prepared =
  let b = Buffer.create 16384 in
  let method_names =
    Support.method_names (List.map Prepared_function.func prepared)
  in
  X86.intel_syntax b;
  Option.iter
    (fun { file; directory } -> X86.source_file b ~directory file)
    debug;
  Support.emit_data b p method_names;
  Support.emit_text b;
  (* [prepare] keeps the program's order, one prepared function each. *)
  List.iteri
    (fun ordinal ((func : Liveoak_ir.Loir.Func.t), prepared) ->
      (* GNU as drops a row for line 0, so a function the compiler makes up
         gets no row at all. *)
      let line =
        match (debug, Liveoak_support.Loc.line func.line) with
        | Some _, line when line > 0 -> Some line
        | Some _, _ | None, _ -> None
      in
      Emit.function_ ?line b ~method_names ~ordinal
        (Prepared_function.func prepared)
        (Prepared_function.liveness prepared)
        (allocate prepared))
    (List.combine p.functions prepared);
  Support.emit_entry b;
  X86.non_executable_stack b;
  Buffer.contents b

let program ?allocate ?debug (p : Liveoak_ir.Loir.t) =
  let allocate = Option.value allocate ~default:(default_allocation debug) in
  Result.map (assemble ~allocate ~debug p) (prepare ~debug p)

let pp_selected formatter ((_, prepared) : selected) =
  List.iter
    (fun prepared ->
      Format.fprintf formatter "%a@.@." Mir.pp_func
        (Prepared_function.func prepared))
    prepared

(* Every failure from here on is a compiler bug: lowering built a broken
   graph, or a later stage broke an invariant of its own. *)
let select_pass debug : (Liveoak_ir.Loir.t, selected) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"select"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:pp_selected
    ~pp_in:Liveoak_ir.Loir_print.pp (fun p ->
      match prepare ~debug p with
      | Ok prepared -> (p, prepared)
      | Error error ->
          Liveoak_support.Diag.errorf ~code:E_INTERNAL "%a" pp_error error)

let x86_pass debug : (selected, string) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"x86"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:Format.pp_print_string
    ~pp_in:pp_selected (fun (p, prepared) ->
      assemble ~allocate:(default_allocation debug) ~debug p prepared)
