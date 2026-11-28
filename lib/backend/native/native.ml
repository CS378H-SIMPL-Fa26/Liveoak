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

(* x86-64 has no multiway branch the selector knows, so a switch becomes a
   chain of comparisons first. *)
let prepare (p : Liveoak_ir.Loir.t) =
  Core.Result.all
    (List.map
       (fun (func : Liveoak_ir.Loir.Func.t) ->
         Result.map_error
           (fun cause -> { function_name = func.name; cause })
           (Prepared_function.create ~literals:p.literals
              (Liveoak_ir.Loir_switch.func func)))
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

module Debug = Liveoak_debug

let code_start = ".Llo_debug_code"
let code_end = ".Llo_debug_code_end"
let entry_end = ".Llo_debug_entry_end"
let function_end ordinal = Printf.sprintf ".Llo_debug_end_%d" ordinal

let target : Debug.Build.target =
  {
    address_size = Addr64;
    field_offset = Abi.field_offset;
    instance_size = Abi.instance_size;
  }

(* Where a source variable lives: the debug build's allocation keeps each in
   its stack home for the whole function. *)
let locate allocation prepared frame name =
  match List.assoc_opt name (Prepared_function.variables prepared) with
  | Some vreg -> (
      match Allocation.pieces allocation vreg with
      | [ { location = Stack; ranges = [ { from = 0; until } ] } ]
        when until = max_int ->
          Debug.Build.Frame_offset
            (X86.Address.frame_offset (Frame.home frame vreg)
            - Abi.frame_base_offset)
      | _ -> invalid_arg ("debug build: no stack home for " ^ name))
  | None -> invalid_arg ("debug build: no register for " ^ name)

(* The source's locals, as opposed to its parameters. *)
let locals prepared (func : Liveoak_ir.Loir.Func.t) =
  List.fold_left
    (fun set (name, vreg) ->
      if List.mem_assoc name func.params then set else Mir.Vreg_set.add vreg set)
    Mir.Vreg_set.empty
    (Prepared_function.variables prepared)

let assemble ~allocate ~debug (p : Liveoak_ir.Loir.t) prepared =
  let b = Buffer.create 16384 in
  let method_names =
    Support.method_names (List.map Prepared_function.func prepared)
  in
  X86.intel_syntax b;
  Option.iter
    (fun { file; directory } ->
      X86.source_file b ~directory file;
      Debug.Encode.line_table_start b)
    debug;
  Support.emit_data b p method_names;
  if Option.is_some debug then (
    X86.text b;
    X86.label b code_start);
  Support.emit_text b;
  let emit ordinal ((func : Liveoak_ir.Loir.Func.t), prepared) =
    let allocation = allocate prepared in
    let emission =
      Option.map
        (fun _ ->
          {
            Emit.line =
              Option.map
                (fun (source : Liveoak_ir.Loir.Source.func) ->
                  Liveoak_support.Loc.line source.line)
                func.source;
            locals = locals prepared func;
            until = function_end ordinal;
          })
        debug
    in
    let frame =
      Emit.function_ ?debug:emission b ~method_names ~ordinal
        (Prepared_function.func prepared)
        (Prepared_function.liveness prepared)
        allocation
    in
    Option.map
      (fun (emission : Emit.debug) ->
        {
          Debug.Build.func;
          until = emission.until;
          locate = locate allocation prepared frame;
        })
      emission
  in
  (* [prepare] keeps the program's order, one prepared function each. *)
  let functions =
    List.mapi
      (fun ordinal f -> (ordinal, f))
      (List.combine p.functions prepared)
  in
  let emit_all = List.filter_map (fun (ordinal, f) -> emit ordinal f) in
  (match debug with
  | None ->
      ignore (emit_all functions);
      Support.emit_entry ~unwind:false b
  | Some { file; directory } ->
      (* The assembler gives code after the last row that row's line, and a
         row cannot say "no line", so the code the compiler makes up goes
         before the source's. *)
      let made, declared =
        List.partition
          (fun (_, ((func : Liveoak_ir.Loir.Func.t), _)) ->
            Option.is_none func.source)
          functions
      in
      ignore (emit_all made);
      Support.emit_entry ~unwind:true b;
      X86.label b entry_end;
      let described = emit_all declared in
      X86.label b code_end;
      Support.emit_global_cells b;
      let globals =
        List.map
          (fun (name, class_name, _) ->
            { Debug.Build.name; class_name; cell = Abi.global_cell_symbol name })
          Support.globals
      in
      Debug.Encode.unit b ~address_size:target.address_size
        (Debug.Build.unit target ~producer:"liveoakc" ~file ~directory
           ~code:(code_start, code_end)
           ~entry:(Abi.entry_symbol, entry_end)
           ~globals p.classes described));
  X86.non_executable_stack b;
  Buffer.contents b

let program ?allocate ?debug (p : Liveoak_ir.Loir.t) =
  let allocate = Option.value allocate ~default:(default_allocation debug) in
  Result.map (assemble ~allocate ~debug p) (prepare p)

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

let x86_pass debug : (selected, string) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"x86"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:Format.pp_print_string
    ~pp_in:pp_selected (fun (p, prepared) ->
      assemble ~allocate:(default_allocation debug) ~debug p prepared)
