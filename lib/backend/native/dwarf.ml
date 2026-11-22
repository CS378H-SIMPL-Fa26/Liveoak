(** DWARF for the source constructs that survive native lowering. The assembler
    builds the line program from .loc; we supply the DIEs and their
    relationships. *)

module Debug = Liveoak_ir.Loir.Debug

let end_label ordinal = Printf.sprintf ".Llo_dwarf_end_%d" ordinal

type function_info = {
  procedure : Debug.procedure;
  ordinal : int;
  locations : (Debug.variable * int) list;
}

let line b fmt =
  Printf.ksprintf (fun text -> Buffer.add_string b (text ^ "\n")) fmt

let byte b value = line b "  .byte %#x" value
let uleb b value = line b "  .uleb128 %d" value

let string b text =
  X86.bytes b text;
  byte b 0

let begin_line_table b =
  line b ".pushsection .debug_line,\"\",@progbits";
  X86.label b ".Llo_dwarf_lines";
  line b ".popsection"

(* DW_TAG, DW_CHILDREN and DW_AT/DW_FORM pairs for our fixed DIE schemas. *)
let abbrev b code tag children attributes =
  uleb b code;
  uleb b tag;
  byte b (if children then 1 else 0);
  List.iter
    (fun (attribute, form) ->
      uleb b attribute;
      uleb b form)
    attributes;
  byte b 0;
  byte b 0

let abbreviations b =
  let name = (0x03, 0x08)
  and size = (0x0b, 0x0f)
  and ty = (0x49, 0x13)
  and file = (0x3a, 0x0b)
  and decl_line = (0x3b, 0x0f)
  and location = (0x02, 0x18) in
  line b ".pushsection .debug_abbrev,\"\",@progbits";
  X86.label b ".Llo_dwarf_abbrev";
  abbrev b 1 0x11 true [ name; (0x1b, 0x08); (0x10, 0x17) ];
  abbrev b 2 0x24 false [ name; size; (0x3e, 0x0b) ];
  abbrev b 3 0x02 true [ name; size ];
  abbrev b 11 0x02 false [ name; size ];
  abbrev b 4 0x0f false [ size; ty ];
  abbrev b 5 0x0d false [ name; ty; (0x38, 0x0f) ];
  abbrev b 6 0x1c false [ ty; (0x38, 0x0f) ];
  let subprogram =
    [
      name;
      (0x6e, 0x08);
      file;
      decl_line;
      (0x11, 0x01);
      (0x12, 0x06);
      (0x40, 0x18);
    ]
  in
  abbrev b 7 0x2e true subprogram;
  abbrev b 8 0x2e true (subprogram @ [ ty ]);
  let variable = [ name; file; decl_line; ty; location ] in
  abbrev b 9 0x34 false variable;
  abbrev b 10 0x05 false (variable @ [ (0x34, 0x0c) ]);
  byte b 0;
  line b ".popsection"

let emit b ~file ~directory (source : Debug.t) functions =
  abbreviations b;
  let class_labels =
    List.mapi
      (fun index (c : Debug.class_) ->
        (c.name, Printf.sprintf ".Llo_dwarf_class_%d" index))
      source.classes
  in
  let class_labels =
    if List.mem_assoc "String" class_labels then class_labels
    else ("String", ".Llo_dwarf_string") :: class_labels
  in
  let ty_label = function
    | Debug.Int -> Some ".Llo_dwarf_int"
    | Bool -> Some ".Llo_dwarf_bool"
    | Class name ->
        Option.map
          (fun label -> label ^ "_ptr")
          (List.assoc_opt name class_labels)
  in
  let ref_type label = line b "  .long %s - .Llo_dwarf_unit" label in
  line b ".pushsection .debug_info,\"\",@progbits";
  X86.label b ".Llo_dwarf_unit";
  line b "  .long .Llo_dwarf_unit_end - .Llo_dwarf_header";
  X86.label b ".Llo_dwarf_header";
  line b "  .short 5";
  byte b 1;
  (* DW_UT_compile *)
  byte b 8;
  line b "  .long .Llo_dwarf_abbrev";
  uleb b 1;
  string b file;
  string b directory;
  line b "  .long .Llo_dwarf_lines";
  let base label name size encoding =
    X86.label b label;
    uleb b 2;
    string b name;
    uleb b size;
    byte b encoding
  in
  base ".Llo_dwarf_int" "int" 4 0x05;
  base ".Llo_dwarf_bool" "bool" 1 0x02;
  let class_type label name size ~has_children members =
    X86.label b label;
    uleb b (if has_children then 3 else 11);
    string b name;
    uleb b size;
    if has_children then (
      members ();
      byte b 0);
    X86.label b (label ^ "_ptr");
    uleb b 4;
    uleb b Abi.slot_size;
    ref_type label
  in
  if
    not
      (List.exists (fun (c : Debug.class_) -> c.name = "String") source.classes)
  then
    class_type ".Llo_dwarf_string" "String" Abi.object_header_size
      ~has_children:false ignore;
  List.iter
    (fun (c : Debug.class_) ->
      let parent =
        Option.bind c.parent (fun name -> List.assoc_opt name class_labels)
      in
      let fields =
        List.filter_map
          (fun (field : Debug.field) ->
            Option.map (fun label -> (field, label)) (ty_label field.ty))
          c.fields
      in
      class_type
        (List.assoc c.name class_labels)
        c.name
        (Abi.instance_size c.field_count)
        ~has_children:(Option.is_some parent || fields <> [])
        (fun () ->
          Option.iter
            (fun label ->
              uleb b 6;
              ref_type label;
              uleb b 0)
            parent;
          List.iter
            (fun ((member : Debug.field), label) ->
              uleb b 5;
              string b member.name;
              ref_type label;
              uleb b (Abi.field_offset member.index))
            fields))
    source.classes;
  let file_line number =
    byte b 0;
    uleb b number
  in
  List.iter
    (fun { procedure = p; ordinal; locations } ->
      let result = Option.bind p.ret ty_label in
      uleb b (if Option.is_some result then 8 else 7);
      string b p.name;
      string b p.linkage;
      file_line p.line;
      X86.quad_symbol b p.linkage;
      line b "  .long %s - %s" (end_label ordinal) p.linkage;
      uleb b 1;
      byte b 0x9c;
      (* DW_OP_call_frame_cfa *)
      Option.iter ref_type result;
      List.iteri
        (fun index ((v : Debug.variable), offset) ->
          Option.iter
            (fun label ->
              uleb b (if v.parameter then 10 else 9);
              string b v.name;
              file_line v.line;
              ref_type label;
              let start = Printf.sprintf ".Llo_dwarf_loc_%d_%d" ordinal index in
              line b "  .uleb128 %s_end - %s" start start;
              X86.label b start;
              byte b 0x91;
              (* DW_OP_fbreg *)
              line b "  .sleb128 %d" offset;
              X86.label b (start ^ "_end");
              if v.parameter then byte b (if v.artificial then 1 else 0))
            (ty_label v.ty))
        locations;
      byte b 0)
    functions;
  byte b 0;
  X86.label b ".Llo_dwarf_unit_end";
  line b ".popsection"
