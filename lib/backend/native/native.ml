module Dwarf = Liveoak_debug.Dwarf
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

module Debug = Liveoak_ir.Loir.Debug

type debug = { file : string; directory : string }

type selected = {
  program : Liveoak_ir.Loir.t;
  prepared : Prepared_function.t list;
  debug : debug option;
  template : Dwarf.template option;
}

let debug ~file ~directory = { file; directory }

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

(* A debug build keeps every value in its stack home, so each variable has one
   location for the whole function. *)
let default_allocation debug =
  match debug with
  | Some _ ->
      fun prepared ->
        Allocation.spill_everything (Prepared_function.func prepared)
  | None -> linear_scan

let stable_home allocation vreg =
  match Allocation.pieces allocation vreg with
  | [ { location = Stack; ranges = [ { from = 0; until } ] } ] ->
      until = max_int
  | _ -> false

let debug_emission functions ordinal allocation prepared
    (procedure : Debug.procedure) : Emit.debug =
  let variables = Prepared_function.variables prepared in
  let homes =
    List.filter_map
      (fun (variable : Debug.variable) ->
        match List.assoc_opt variable.name variables with
        | Some vreg when stable_home allocation vreg -> Some (variable, vreg)
        | _ -> None)
      procedure.variables
  in
  let locals =
    List.fold_left
      (fun locals (variable, vreg) ->
        if variable.Debug.parameter then locals
        else Mir.Vreg_set.add vreg locals)
      Mir.Vreg_set.empty homes
  in
  let record_frame frame =
    let locations =
      List.map
        (fun ((variable : Debug.variable), vreg) ->
          let offset = X86.Address.frame_offset (Frame.home frame vreg) in
          ( variable.Debug.name,
            Dwarf.Frame_offset (offset - (2 * Abi.slot_size)) ))
        homes
    in
    functions :=
      {
        Dwarf.linkage = procedure.linkage;
        until = Dwarf.end_label ordinal;
        locate = (fun var -> List.assoc_opt var locations);
      }
      :: !functions
  in
  { line = Some procedure.line; locals; record_frame }

let prepare_debug debug (p : Liveoak_ir.Loir.t) =
  match (debug, p.debug) with
  | Some { file; directory }, Some source ->
      Some (Dwarf.prepare ~file ~directory source)
  | _ -> None

let assemble ~allocate { program = p; prepared; debug; template } =
  let b = Buffer.create 16384 in
  let method_names =
    Support.method_names (List.map Prepared_function.func prepared)
  in
  X86.intel_syntax b;
  Option.iter
    (fun { file; directory } ->
      Dwarf.source_file b ~directory file;
      if Option.is_some template then Dwarf.begin_line_table b)
    debug;
  Support.emit_data b p method_names;
  Support.emit_text b;
  (* [prepare] keeps the program's order, one prepared function each. *)
  let functions = ref [] in
  List.iteri
    (fun ordinal ((func : Liveoak_ir.Loir.Func.t), prepared) ->
      (* GNU as drops a row for line 0, so a function the compiler makes up
         gets no row at all. *)
      let line =
        match (debug, Liveoak_support.Loc.line func.line) with
        | Some _, line when line > 0 -> Some line
        | Some _, _ | None, _ -> None
      in
      let allocation = allocate prepared in
      let emission_debug =
        match (debug, p.debug, line) with
        | None, _, _ -> None
        | Some _, Some source, Some _ ->
            Option.map
              (debug_emission functions ordinal allocation prepared)
              (List.assoc_opt func.name source.procedures)
        | Some _, _, _ ->
            Some
              {
                Emit.line = None;
                locals = Mir.Vreg_set.empty;
                record_frame = ignore;
              }
      in
      Emit.function_ ?line ?debug:emission_debug b ~method_names ~ordinal
        (Prepared_function.func prepared)
        (Prepared_function.liveness prepared)
        allocation)
    (List.combine p.functions prepared);
  Support.emit_entry ~unwind:(Option.is_some debug) b;
  (match template with
  | Some template ->
      let target =
        {
          Dwarf.address_size = Addr64;
          instance_size = Abi.instance_size;
          field_offset = Abi.field_offset;
        }
      in
      let unit = Dwarf.resolve ~target (List.rev !functions) template in
      Dwarf.emit_unit b target.address_size unit
  | None -> ());
  X86.non_executable_stack b;
  Buffer.contents b

let program ?allocate ?debug (p : Liveoak_ir.Loir.t) =
  let allocate = Option.value allocate ~default:(default_allocation debug) in
  let template = prepare_debug debug p in
  Result.map
    (fun prepared ->
      assemble ~allocate { program = p; prepared; debug; template })
    (prepare p)

let pp_selected formatter { prepared; _ } =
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
      let template = prepare_debug debug p in
      match prepare p with
      | Ok prepared -> { program = p; prepared; debug; template }
      | Error error ->
          Liveoak_support.Diag.errorf ~code:E_INTERNAL "%a" pp_error error)

let x86_pass : (selected, string) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"x86"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:Format.pp_print_string
    ~pp_in:pp_selected (fun selected ->
      assemble ~allocate:(default_allocation selected.debug) selected)
