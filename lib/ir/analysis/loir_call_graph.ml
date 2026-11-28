open Loir
module Function_set = Set.Make (String)
module Function_map = Map.Make (String)

type target =
  | Internal of symbol
  | Runtime of symbol
  | Intrinsic of Method_ref.t

module Target_order = struct
  type t = target

  let compare = Stdlib.compare
end

module Target_set = Set.Make (Target_order)
module Target_map = Map.Make (Target_order)

type call_kind =
  | Direct
  | Virtual
  | Indirect
  | Runtime_call
  | Write_barrier
  | Abort_call
  | Null_abort

type program_point = {
  function_name : symbol;
  block : label;
  instruction_index : int;
}

type callsite = {
  point : program_point;
  kind : call_kind;
  targets : Target_set.t;
  may_gc : bool;
  returns : bool;
}

type t = {
  entry : symbol option;
  callsites : callsite list;
  by_caller : callsite list Function_map.t;
  by_callee : callsite list Target_map.t;
  successors : Function_set.t Function_map.t;
  reachable_functions : Function_set.t;
}

let method_symbol (method_ : Method_ref.t) =
  Printf.sprintf "lo.user.%s.%s" method_.owner method_.name

let function_names (program : Loir.t) =
  List.fold_left
    (fun names (func : Func.t) -> Function_set.add func.name names)
    Function_set.empty program.functions

let target_for_symbol functions symbol =
  if Function_set.mem symbol functions then Internal symbol else Runtime symbol

let target_for_method functions method_ =
  let symbol = method_symbol method_ in
  if Function_set.mem symbol functions then Internal symbol
  else Intrinsic method_

let parent_map (program : Loir.t) =
  List.fold_left
    (fun parents (class_ : Class.t) ->
      Function_map.add class_.name class_.parent parents)
    Function_map.empty program.classes

let is_subclass parents ~sub ~super =
  let rec walk seen name =
    if String.equal name super then true
    else if Function_set.mem name seen then false
    else
      match Function_map.find_opt name parents with
      | Some (Some parent) -> walk (Function_set.add name seen) parent
      | Some None | None -> false
  in
  walk Function_set.empty sub

let virtual_targets program functions dispatch =
  let parents = parent_map program in
  let targets =
    List.fold_left
      (fun targets (class_ : Class.t) ->
        if is_subclass parents ~sub:class_.name ~super:dispatch.receiver_class
        then
          match List.nth_opt class_.vtable dispatch.slot with
          | Some method_ ->
              Target_set.add (target_for_method functions method_) targets
          | None -> targets
        else targets)
      Target_set.empty program.classes
  in
  if Target_set.is_empty targets then
    Target_set.singleton
      (target_for_method functions
         {
           Method_ref.owner = dispatch.method_owner;
           name = dispatch.method_name;
         })
  else targets

let singleton target = Target_set.singleton target

(* The functions whose address the code itself takes, as a generator's factory
   does with its resume function. An indirect call without a dispatch record
   can reach any of these; vtable slots are read only through calls that carry
   one. *)
let address_taken (program : Loir.t) functions =
  let instr_operands : Instr.t -> Operand.t list = function
    | Binary { lhs; rhs; _ } -> [ lhs; rhs ]
    | Unary { operand; _ } -> [ operand ]
    | Copy { src; _ } -> [ src ]
    | Load { base; _ } -> [ base ]
    | Store { base; value; _ } | Gc_write_barrier { base; value; _ } ->
        [ base; value ]
    | Call { args; _ } -> args
    | Call_indirect { callee; args; _ } -> callee :: args
    | Nullcheck { ptr; _ } -> [ ptr ]
    | Source_line _ | Keep_alive _ -> []
  in
  let terminator_operands : Terminator.t -> Operand.t list = function
    | Br _ | Ret None -> []
    | Cbr { cond; _ } -> [ cond ]
    | Ret (Some value) | Suspend { value; _ } | Switch { value; _ } -> [ value ]
    | Abort { args; _ } -> args
  in
  let add targets = function
    | Operand.Global symbol when Function_set.mem symbol functions ->
        Target_set.add (Internal symbol) targets
    | _ -> targets
  in
  List.fold_left
    (fun targets (func : Func.t) ->
      List.fold_left
        (fun targets (block : Block.t) ->
          List.fold_left add
            (List.fold_left
               (fun targets instr ->
                 List.fold_left add targets (instr_operands instr))
               targets block.instrs)
            (terminator_operands block.terminator))
        targets func.blocks)
    Target_set.empty program.functions

let site_for_instr program functions ~indirect point = function
  | Instr.Call { callee; _ } ->
      let target = target_for_symbol functions callee in
      let kind = match target with Internal _ -> Direct | _ -> Runtime_call in
      Some
        {
          point;
          kind;
          targets = singleton target;
          may_gc = true;
          returns = true;
        }
  | Call_indirect { dispatch; _ } ->
      let kind, targets =
        match dispatch with
        | Some dispatch -> (Virtual, virtual_targets program functions dispatch)
        | None -> (Indirect, indirect)
      in
      Some { point; kind; targets; may_gc = true; returns = true }
  | Gc_write_barrier _ ->
      Some
        {
          point;
          kind = Write_barrier;
          targets = singleton (Runtime "lo_gc_write_barrier");
          may_gc = true;
          returns = true;
        }
  | Nullcheck _ ->
      Some
        {
          point;
          kind = Null_abort;
          targets = singleton (Runtime "lo_abort_null_receiver");
          may_gc = true;
          returns = false;
        }
  | Binary _ | Unary _ | Copy _ | Load _ | Store _ | Source_line _
  | Keep_alive _ ->
      None

let site_for_terminator functions point = function
  | Terminator.Abort { callee; _ } ->
      Some
        {
          point;
          kind = Abort_call;
          targets = singleton (target_for_symbol functions callee);
          may_gc = true;
          returns = false;
        }
  | Br _ | Cbr _ | Ret _ | Suspend _ | Switch _ -> None

let collect_callsites program functions =
  let indirect = address_taken program functions in
  List.concat_map
    (fun (func : Func.t) ->
      List.concat_map
        (fun (block : Block.t) ->
          let instruction_sites =
            List.filter_map
              (fun (index, instr) ->
                site_for_instr program functions ~indirect
                  {
                    function_name = func.name;
                    block = block.label;
                    instruction_index = index;
                  }
                  instr)
              (List.mapi (fun index instr -> (index, instr)) block.instrs)
          in
          let terminator_site =
            site_for_terminator functions
              {
                function_name = func.name;
                block = block.label;
                instruction_index = List.length block.instrs;
              }
              block.terminator
          in
          instruction_sites
          @ match terminator_site with Some site -> [ site ] | None -> [])
        func.blocks)
    program.functions

let index_callsites callsites =
  List.fold_left
    (fun (by_caller, by_callee) site ->
      let by_caller =
        Function_map.update site.point.function_name
          (function
            | None -> Some [ site ] | Some sites -> Some (site :: sites))
          by_caller
      in
      let by_callee =
        Target_set.fold
          (fun target map ->
            Target_map.update target
              (function
                | None -> Some [ site ] | Some sites -> Some (site :: sites))
              map)
          site.targets by_callee
      in
      (by_caller, by_callee))
    (Function_map.empty, Target_map.empty)
    callsites

let internal_successors callsites functions =
  let initial =
    Function_set.fold
      (fun function_name map ->
        Function_map.add function_name Function_set.empty map)
      functions Function_map.empty
  in
  List.fold_left
    (fun map site ->
      let internal =
        Target_set.fold
          (fun target acc ->
            match target with
            | Internal name -> Function_set.add name acc
            | Runtime _ | Intrinsic _ -> acc)
          site.targets Function_set.empty
      in
      Function_map.update site.point.function_name
        (function
          | None -> Some internal
          | Some old -> Some (Function_set.union old internal))
        map)
    initial callsites

let reachable_from entry successors =
  let rec visit pending visited =
    match pending with
    | [] -> visited
    | name :: rest when Function_set.mem name visited -> visit rest visited
    | name :: rest ->
        let visited = Function_set.add name visited in
        let next =
          match Function_map.find_opt name successors with
          | None -> []
          | Some targets -> Function_set.elements targets
        in
        visit (next @ rest) visited
  in
  visit [ entry ] Function_set.empty

let build program =
  let functions = function_names program in
  let entry =
    if Function_set.mem Symbols.start functions then Some Symbols.start
    else None
  in
  let callsites = collect_callsites program functions in
  let by_caller, by_callee = index_callsites callsites in
  let by_caller = Function_map.map List.rev by_caller in
  let by_callee = Target_map.map List.rev by_callee in
  let successors = internal_successors callsites functions in
  let reachable_functions =
    match entry with
    | None -> Function_set.empty
    | Some entry -> reachable_from entry successors
  in
  { entry; callsites; by_caller; by_callee; successors; reachable_functions }

let entry graph = graph.entry
let callsites graph = graph.callsites

let callsites_from graph function_name =
  match Function_map.find_opt function_name graph.by_caller with
  | Some sites -> sites
  | None -> []

let callsites_to graph target =
  match Target_map.find_opt target graph.by_callee with
  | Some sites -> sites
  | None -> []

let successors graph function_name =
  match Function_map.find_opt function_name graph.successors with
  | Some functions -> functions
  | None -> Function_set.empty

let reachable_functions graph = graph.reachable_functions

let pp_target ppf = function
  | Internal name -> Format.fprintf ppf "internal %s" name
  | Runtime name -> Format.fprintf ppf "runtime %s" name
  | Intrinsic method_ ->
      Format.fprintf ppf "intrinsic %s.%s" method_.owner method_.name

let string_of_kind = function
  | Direct -> "direct"
  | Virtual -> "virtual"
  | Indirect -> "indirect"
  | Runtime_call -> "runtime"
  | Write_barrier -> "barrier"
  | Abort_call -> "abort"
  | Null_abort -> "null-abort"

let pp ppf graph =
  Format.fprintf ppf "call graph entry %s@."
    (match graph.entry with Some name -> name | None -> "<missing>");
  List.iter
    (fun site ->
      Format.fprintf ppf "  %s:%s:%d %s -> %a@." site.point.function_name
        site.point.block site.point.instruction_index (string_of_kind site.kind)
        (Format.pp_print_list
           ~pp_sep:(fun ppf () -> Format.fprintf ppf ", ")
           pp_target)
        (Target_set.elements site.targets))
    graph.callsites
