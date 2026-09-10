type value_type = I32
type label = int

type instruction =
  | Unreachable
  | Nop
  | Block of label * instruction list
  | Loop of label * instruction list
  | If of value_type option * instruction list * instruction list
  | Br of label
  | Br_if of label
  | Return
  | Call of string
  | Data_address of string
  | Local_get of int
  | Local_set of int
  | I32_const of int32
  | I32_eqz
  | I32_eq
  | I32_lt_s
  | I32_gt_s
  | I32_add
  | I32_sub
  | I32_mul
  | I32_div_s
  | I32_rem_s
  | I32_and
  | I32_or

type func = {
  name : string;
  parameter_count : int;
  local_count : int;
  result_count : int;
  body : instruction list;
}

type import = {
  import_name : string;
  import_parameters : int;
  import_results : int;
}

module String_map = Map.Make (String)

let value_types count = String.concat ", " (List.init count (fun _ -> "i32"))

let signature name parameters results =
  Printf.sprintf ".functype %s (%s) -> (%s)" name (value_types parameters)
    (value_types results)

let branch_depth target labels =
  let rec find depth = function
    | [] -> invalid_arg "Wasm_asm: branch target is not in scope"
    | Some label :: _ when label = target -> depth
    | _ :: rest -> find (depth + 1) rest
  in
  find 0 labels

let to_string ~imports functions =
  let output = Buffer.create 1024 in
  let line text = Buffer.add_string output (text ^ "\n") in
  let emit text = line ("  " ^ text) in
  let data = ref String_map.empty in
  let address bytes =
    match String_map.find_opt bytes !data with
    | Some name -> name
    | None ->
        let name = ".L.data." ^ Int.to_string (String_map.cardinal !data) in
        data := String_map.add bytes name !data;
        name
  in
  let rec instruction labels = function
    | Block (label, body) ->
        emit "block";
        List.iter (instruction (Some label :: labels)) body;
        emit "end_block"
    | Loop (label, body) ->
        emit "loop";
        List.iter (instruction (Some label :: labels)) body;
        emit "end_loop"
    | If (result, yes, no) ->
        emit (match result with None -> "if" | Some I32 -> "if i32");
        List.iter (instruction (None :: labels)) yes;
        emit "else";
        List.iter (instruction (None :: labels)) no;
        emit "end_if"
    | Br label -> emit ("br " ^ Int.to_string (branch_depth label labels))
    | Br_if label -> emit ("br_if " ^ Int.to_string (branch_depth label labels))
    | Call name -> emit ("call " ^ name)
    | Data_address bytes -> emit ("i32.const " ^ address bytes)
    | Local_get slot -> emit ("local.get " ^ Int.to_string slot)
    | Local_set slot -> emit ("local.set " ^ Int.to_string slot)
    | I32_const value -> emit ("i32.const " ^ Int32.to_string value)
    | Unreachable -> emit "unreachable"
    | Nop -> emit "nop"
    | Return -> emit "return"
    | I32_eqz -> emit "i32.eqz"
    | I32_eq -> emit "i32.eq"
    | I32_lt_s -> emit "i32.lt_s"
    | I32_gt_s -> emit "i32.gt_s"
    | I32_add -> emit "i32.add"
    | I32_sub -> emit "i32.sub"
    | I32_mul -> emit "i32.mul"
    | I32_div_s -> emit "i32.div_s"
    | I32_rem_s -> emit "i32.rem_s"
    | I32_and -> emit "i32.and"
    | I32_or -> emit "i32.or"
  in
  (* Forward signatures allow recursion and calls to later methods. *)
  List.iter
    (fun import ->
      line
        (signature import.import_name import.import_parameters
           import.import_results))
    imports;
  List.iter
    (fun func ->
      line (signature func.name func.parameter_count func.result_count))
    functions;
  List.iter
    (fun func ->
      line "";
      line (Printf.sprintf ".section .text.%s,\"\",@" func.name);
      line (".globl " ^ func.name);
      line (".type " ^ func.name ^ ",@function");
      line (func.name ^ ":");
      emit (signature func.name func.parameter_count func.result_count);
      if func.local_count > 0 then
        emit (".local " ^ value_types func.local_count);
      List.iter (instruction []) func.body;
      emit "end_function")
    functions;
  String_map.iter
    (fun bytes name ->
      line "";
      line (Printf.sprintf ".section .rodata.%s,\"\",@" name);
      line (".type " ^ name ^ ",@object");
      line (name ^ ":");
      (* Numeric bytes avoid assembly escaping rules and preserve UTF-8 and NUL.
         Reserve a byte for the empty literal so its address denotes storage. *)
      if String.length bytes = 0 then emit ".int8 0"
      else
        String.iter
          (fun byte -> emit (".int8 " ^ Int.to_string (Char.code byte)))
          bytes;
      line (Printf.sprintf ".size %s, %d" name (max 1 (String.length bytes))))
    !data;
  Buffer.contents output
