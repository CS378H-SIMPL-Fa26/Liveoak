open Loir
module Function_map = Map.Make (String)

type error =
  | Duplicate_function of symbol
  | Missing_entry of symbol
  | Invalid_cfg of { function_name : symbol; error : Loir_cfg.error }

type t = { cfgs : Loir_cfg.t Function_map.t; call_graph : Loir_call_graph.t }

let build (program : Loir.t) =
  let cfgs, names, errors_rev =
    List.fold_left
      (fun (cfgs, names, errors) (func : Func.t) ->
        let duplicate = Function_map.mem func.name names in
        let names =
          if duplicate then names else Function_map.add func.name () names
        in
        let errors =
          if duplicate then Duplicate_function func.name :: errors else errors
        in
        match Loir_cfg.build func with
        | Error cfg_errors ->
            let errors =
              List.fold_left
                (fun errors error ->
                  Invalid_cfg { function_name = func.name; error } :: errors)
                errors cfg_errors
            in
            (cfgs, names, errors)
        | Ok cfg ->
            let cfgs =
              if duplicate then cfgs else Function_map.add func.name cfg cfgs
            in
            (cfgs, names, errors))
      (Function_map.empty, Function_map.empty, [])
      program.functions
  in
  let errors_rev =
    if Function_map.mem Symbols.start names then errors_rev
    else Missing_entry Symbols.start :: errors_rev
  in
  if errors_rev <> [] then Error (List.rev errors_rev)
  else Ok { cfgs; call_graph = Loir_call_graph.build program }

let cfgs graph = graph.cfgs

let find_cfg graph function_name =
  Function_map.find_opt function_name graph.cfgs

let call_graph graph = graph.call_graph

let pp_error ppf = function
  | Duplicate_function name ->
      Format.fprintf ppf "duplicate function symbol %s" name
  | Missing_entry name -> Format.fprintf ppf "missing program entry %s" name
  | Invalid_cfg { function_name; error } ->
      Format.fprintf ppf "invalid CFG for %s: %a" function_name
        Loir_cfg.pp_error error
