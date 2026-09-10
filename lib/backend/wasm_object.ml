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
module String_set = Set.Make (String)

module Bytes = struct
  type t = Buffer.t

  let create () = Buffer.create 128
  let length = Buffer.length
  let byte buffer value = Buffer.add_char buffer (Char.chr value)
  let string = Buffer.add_string
  let contents = Buffer.contents

  let rec u32 buffer value =
    let current = value land 0x7f in
    let remaining = value lsr 7 in
    byte buffer (if remaining = 0 then current else current lor 0x80);
    if remaining <> 0 then u32 buffer remaining

  let rec i32 buffer value =
    let current = Int32.to_int (Int32.logand value 0x7fl) in
    let remaining = Int32.shift_right value 7 in
    let sign_set = current land 0x40 <> 0 in
    let finished =
      (Int32.equal remaining Int32.zero && not sign_set)
      || (Int32.equal remaining Int32.minus_one && sign_set)
    in
    byte buffer (if finished then current else current lor 0x80);
    if not finished then i32 buffer remaining

  (* Relocated LEB operands always occupy five bytes so the linker can replace
     them without moving the rest of the function body. *)
  let padded_u32 buffer value =
    for shift = 0 to 3 do
      byte buffer ((value lsr (shift * 7)) land 0x7f lor 0x80)
    done;
    byte buffer ((value lsr 28) land 0x0f)

  let padded_i32_zero buffer =
    for _ = 1 to 4 do
      byte buffer 0x80
    done;
    byte buffer 0x00

  let name buffer value =
    u32 buffer (String.length value);
    string buffer value
end

module Convention = struct
  let linking_version = 2
  let segment_info = 5
  let symbol_table = 8
  let undefined_symbol = 0x10
  let function_index_relocation = 0
  let memory_address_relocation = 4

  (* Type, import, function, then code. Section indices are zero-based. *)
  let code_section = 3
end

type data_segment = { name : string; contents : string }

type symbol =
  | Function of { name : string; index : int; undefined : bool }
  | Data of { name : string; segment : int; offset : int; size : int }

type relocation =
  | Function_index of { offset : int; symbol : int }
  | Memory_address of { offset : int; symbol : int; addend : int32 }

let vector buffer values encode =
  Bytes.u32 buffer (List.length values);
  List.iter (encode buffer) values

let section id payload =
  let encoded = Bytes.create () in
  Bytes.byte encoded id;
  Bytes.u32 encoded (String.length payload);
  Bytes.string encoded payload;
  Bytes.contents encoded

let custom_section name payload =
  let encoded = Bytes.create () in
  Bytes.name encoded name;
  Bytes.string encoded payload;
  section 0 (Bytes.contents encoded)

let value_types buffer count =
  Bytes.u32 buffer count;
  for _ = 1 to count do
    Bytes.byte buffer 0x7f
  done

let type_section imports functions =
  let signatures =
    List.map
      (fun import -> (import.import_parameters, import.import_results))
      imports
    @ List.map (fun func -> (func.parameter_count, func.result_count)) functions
  in
  let payload = Bytes.create () in
  vector payload signatures (fun buffer (parameters, results) ->
      Bytes.byte buffer 0x60;
      value_types buffer parameters;
      value_types buffer results);
  section 1 (Bytes.contents payload)

let import_section imports ~memory =
  let payload = Bytes.create () in
  Bytes.u32 payload (List.length imports + if memory then 1 else 0);
  List.iteri
    (fun type_index import ->
      Bytes.name payload "env";
      Bytes.name payload import.import_name;
      Bytes.byte payload 0x00;
      Bytes.u32 payload type_index)
    imports;
  if memory then (
    Bytes.name payload "env";
    Bytes.name payload "__linear_memory";
    Bytes.byte payload 0x02;
    Bytes.byte payload 0x00;
    Bytes.u32 payload 0);
  section 2 (Bytes.contents payload)

let function_section imports functions =
  let first_type = List.length imports in
  let payload = Bytes.create () in
  vector payload
    (List.mapi (fun index _ -> first_type + index) functions)
    Bytes.u32;
  section 3 (Bytes.contents payload)

module Data_pool = struct
  type t = {
    segment : data_segment option;
    symbols : symbol list;
    symbol_names : string String_map.t;
  }

  let rec collect_instruction strings = function
    | Data_address bytes -> String_set.add bytes strings
    | Block (_, body) | Loop (_, body) ->
        List.fold_left collect_instruction strings body
    | If (_, yes, no) ->
        List.fold_left collect_instruction
          (List.fold_left collect_instruction strings yes)
          no
    | _ -> strings

  let collect functions =
    List.fold_left
      (fun strings func -> List.fold_left collect_instruction strings func.body)
      String_set.empty functions
    |> String_set.elements

  let create functions =
    match collect functions with
    | [] -> { segment = None; symbols = []; symbol_names = String_map.empty }
    | strings ->
        let contents = Buffer.create 128 in
        let symbols, symbol_names =
          List.mapi (fun index string -> (index, string)) strings
          |> List.fold_left
               (fun (symbols, names) (index, string) ->
                 let name = "lo.str." ^ Int.to_string index in
                 let offset = Buffer.length contents in
                 Buffer.add_string contents string;
                 ( Data
                     { name; segment = 0; offset; size = String.length string }
                   :: symbols,
                   String_map.add string name names ))
               ([], String_map.empty)
        in
        {
          segment =
            Some
              { name = ".rodata.liveoak"; contents = Buffer.contents contents };
          symbols = List.rev symbols;
          symbol_names;
        }
end

module Symbols = struct
  let create imports functions data_symbols =
    let imported =
      List.mapi
        (fun index import ->
          Function { name = import.import_name; index; undefined = true })
        imports
    in
    let first_function = List.length imports in
    let defined =
      List.mapi
        (fun offset (func : func) ->
          Function
            {
              name = func.name;
              index = first_function + offset;
              undefined = false;
            })
        functions
    in
    imported @ defined @ data_symbols

  let name = function Function { name; _ } | Data { name; _ } -> name

  let function_indices symbols =
    List.fold_left
      (fun indices -> function
        | Function { name; index; _ } -> String_map.add name index indices
        | Data _ -> indices)
      String_map.empty symbols

  let symbol_indices symbols =
    List.mapi (fun index symbol -> (name symbol, index)) symbols
    |> List.fold_left
         (fun indices (name, index) -> String_map.add name index indices)
         String_map.empty
end

let branch_depth target labels =
  let rec find depth = function
    | [] -> failwith "Wasm_object: branch target is not in scope"
    | Some label :: _ when label = target -> depth
    | _ :: rest -> find (depth + 1) rest
  in
  find 0 labels

let move_relocation delta = function
  | Function_index relocation ->
      Function_index { relocation with offset = delta + relocation.offset }
  | Memory_address relocation ->
      Memory_address { relocation with offset = delta + relocation.offset }

let encode_function function_indices symbol_indices data_symbols func =
  let body = Bytes.create () in
  if func.local_count = 0 then Bytes.u32 body 0
  else (
    Bytes.u32 body 1;
    Bytes.u32 body func.local_count;
    Bytes.byte body 0x7f);
  let relocations = ref [] in
  let call name =
    Bytes.byte body 0x10;
    let offset = Bytes.length body in
    Bytes.padded_u32 body (String_map.find name function_indices);
    relocations :=
      Function_index { offset; symbol = String_map.find name symbol_indices }
      :: !relocations
  in
  let rec instruction labels = function
    | Unreachable -> Bytes.byte body 0x00
    | Nop -> Bytes.byte body 0x01
    | Block (label, instructions) ->
        Bytes.byte body 0x02;
        Bytes.byte body 0x40;
        List.iter (instruction (Some label :: labels)) instructions;
        Bytes.byte body 0x0b
    | Loop (label, instructions) ->
        Bytes.byte body 0x03;
        Bytes.byte body 0x40;
        List.iter (instruction (Some label :: labels)) instructions;
        Bytes.byte body 0x0b
    | If (result, yes, no) ->
        Bytes.byte body 0x04;
        Bytes.byte body (match result with None -> 0x40 | Some I32 -> 0x7f);
        List.iter (instruction (None :: labels)) yes;
        Bytes.byte body 0x05;
        List.iter (instruction (None :: labels)) no;
        Bytes.byte body 0x0b
    | Br label ->
        Bytes.byte body 0x0c;
        Bytes.u32 body (branch_depth label labels)
    | Br_if label ->
        Bytes.byte body 0x0d;
        Bytes.u32 body (branch_depth label labels)
    | Return -> Bytes.byte body 0x0f
    | Call name -> call name
    | Data_address bytes ->
        Bytes.byte body 0x41;
        let offset = Bytes.length body in
        Bytes.padded_i32_zero body;
        let name = String_map.find bytes data_symbols in
        relocations :=
          Memory_address
            {
              offset;
              symbol = String_map.find name symbol_indices;
              addend = Int32.zero;
            }
          :: !relocations
    | Local_get slot ->
        Bytes.byte body 0x20;
        Bytes.u32 body slot
    | Local_set slot ->
        Bytes.byte body 0x21;
        Bytes.u32 body slot
    | I32_const value ->
        Bytes.byte body 0x41;
        Bytes.i32 body value
    | I32_eqz -> Bytes.byte body 0x45
    | I32_eq -> Bytes.byte body 0x46
    | I32_lt_s -> Bytes.byte body 0x48
    | I32_gt_s -> Bytes.byte body 0x4a
    | I32_add -> Bytes.byte body 0x6a
    | I32_sub -> Bytes.byte body 0x6b
    | I32_mul -> Bytes.byte body 0x6c
    | I32_div_s -> Bytes.byte body 0x6d
    | I32_rem_s -> Bytes.byte body 0x6f
    | I32_and -> Bytes.byte body 0x71
    | I32_or -> Bytes.byte body 0x72
  in
  List.iter (instruction []) func.body;
  Bytes.byte body 0x0b;
  (Bytes.contents body, List.rev !relocations)

let code_section function_indices symbol_indices data_symbols functions =
  let payload = Bytes.create () in
  Bytes.u32 payload (List.length functions);
  let relocations = ref [] in
  List.iter
    (fun func ->
      let body, body_relocations =
        encode_function function_indices symbol_indices data_symbols func
      in
      Bytes.u32 payload (String.length body);
      let body_offset = Bytes.length payload in
      Bytes.string payload body;
      relocations :=
        List.rev_append
          (List.map (move_relocation body_offset) body_relocations)
          !relocations)
    functions;
  (section 10 (Bytes.contents payload), List.rev !relocations)

let data_section segment =
  let payload = Bytes.create () in
  Bytes.u32 payload 1;
  Bytes.u32 payload 0;
  Bytes.byte payload 0x41;
  Bytes.i32 payload Int32.zero;
  Bytes.byte payload 0x0b;
  Bytes.u32 payload (String.length segment.contents);
  Bytes.string payload segment.contents;
  section 11 (Bytes.contents payload)

let subsection id contents =
  let encoded = Bytes.create () in
  Bytes.byte encoded id;
  Bytes.u32 encoded (String.length contents);
  Bytes.string encoded contents;
  Bytes.contents encoded

let segment_info segments =
  let contents = Bytes.create () in
  vector contents segments (fun buffer segment ->
      Bytes.name buffer segment.name;
      Bytes.u32 buffer 0;
      Bytes.u32 buffer 0);
  subsection Convention.segment_info (Bytes.contents contents)

let symbol_table symbols =
  let contents = Bytes.create () in
  vector contents symbols (fun buffer -> function
    | Function { name; index; undefined } ->
        Bytes.byte buffer 0x00;
        Bytes.u32 buffer (if undefined then Convention.undefined_symbol else 0);
        Bytes.u32 buffer index;
        if not undefined then Bytes.name buffer name
    | Data { name; segment; offset; size } ->
        Bytes.byte buffer 0x01;
        Bytes.u32 buffer 0;
        Bytes.name buffer name;
        Bytes.u32 buffer segment;
        Bytes.u32 buffer offset;
        Bytes.u32 buffer size);
  subsection Convention.symbol_table (Bytes.contents contents)

let linking_section segments symbols =
  let payload = Bytes.create () in
  Bytes.u32 payload Convention.linking_version;
  Bytes.string payload (segment_info segments);
  Bytes.string payload (symbol_table symbols);
  custom_section "linking" (Bytes.contents payload)

let relocation_section relocations =
  let payload = Bytes.create () in
  Bytes.u32 payload Convention.code_section;
  vector payload relocations (fun buffer -> function
    | Function_index { offset; symbol } ->
        Bytes.byte buffer Convention.function_index_relocation;
        Bytes.u32 buffer offset;
        Bytes.u32 buffer symbol
    | Memory_address { offset; symbol; addend } ->
        Bytes.byte buffer Convention.memory_address_relocation;
        Bytes.u32 buffer offset;
        Bytes.u32 buffer symbol;
        Bytes.i32 buffer addend);
  custom_section "reloc.CODE" (Bytes.contents payload)

let encode ~imports functions =
  let data = Data_pool.create functions in
  let symbols = Symbols.create imports functions data.symbols in
  let code, relocations =
    code_section
      (Symbols.function_indices symbols)
      (Symbols.symbol_indices symbols)
      data.symbol_names functions
  in
  let object_file = Bytes.create () in
  Bytes.string object_file "\x00asm\x01\x00\x00\x00";
  Bytes.string object_file (type_section imports functions);
  Bytes.string object_file
    (import_section imports ~memory:(Option.is_some data.segment));
  Bytes.string object_file (function_section imports functions);
  Bytes.string object_file code;
  Option.iter
    (fun segment -> Bytes.string object_file (data_section segment))
    data.segment;
  Bytes.string object_file
    (linking_section (Option.to_list data.segment) symbols);
  Bytes.string object_file (relocation_section relocations);
  Stdlib.Bytes.of_string (Bytes.contents object_file)
