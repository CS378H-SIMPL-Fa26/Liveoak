module Debug = Liveoak_ir.Loir.Debug

type address_size = Addr32 | Addr64

type target = {
  address_size : address_size;
  instance_size : int -> int;
  field_offset : int -> int;
}

type function_info = {
  procedure : Debug.procedure;
  ordinal : int;
  locations : (Debug.variable * int) list;
}

type tag =
  | Compile_unit
  | Base_type
  | Class_type
  | Pointer_type
  | Member
  | Inheritance
  | Subprogram
  | Variable
  | Formal_parameter

type type_ref = Type_ref of string
type encoding = Signed | Boolean
type location = Frame_base_offset of int | Call_frame_cfa

(* Each constructor defines both the abbreviation and the payload it accepts. *)
type attribute =
  | Name of string
  | Directory of string
  | Statement_list
  | Byte_size of int
  | Encoding of encoding
  | Type of type_ref
  | Member_offset of int
  | Linkage_name of string
  | Decl_file
  | Decl_line of int
  | Low_pc of string
  | High_pc_delta of { first : string; last : string }
  | Frame_base of location
  | Location of location
  | Artificial of bool

type die = {
  tag : tag;
  label : string option;
  attributes : attribute list;
  children : die list;
}

let die ?label ?(children = []) tag attributes =
  { tag; label; attributes; children }

let end_label ordinal = Printf.sprintf ".Llo_dwarf_end_%d" ordinal
let line b fmt = Printf.ksprintf (fun s -> Buffer.add_string b (s ^ "\n")) fmt
let byte b n = line b "  .byte %#x" n
let uleb b n = line b "  .uleb128 %d" n
let label b name = line b "%s:" name

let string b text =
  String.iter (fun c -> byte b (Char.code c)) text;
  byte b 0

let section b name emit =
  line b ".pushsection %s,\"\",@progbits" name;
  emit ();
  line b ".popsection"

let quoted text =
  let b = Buffer.create (String.length text + 2) in
  Buffer.add_char b '"';
  String.iter
    (function
      | ('"' | '\\') as c ->
          Buffer.add_char b '\\';
          Buffer.add_char b c
      | c -> Buffer.add_char b c)
    text;
  Buffer.add_char b '"';
  Buffer.contents b

let source_file b ~directory name =
  line b ".file 0 %s %s" (quoted directory) (quoted name)

type line_kind = Declaration | Statement | Prologue_end

let source_line b kind number =
  match kind with
  | Declaration -> line b ".loc 0 %d 0 is_stmt 0" number
  | Statement -> line b ".loc 0 %d 0 is_stmt 1" number
  | Prologue_end -> line b ".loc 0 %d 0 is_stmt 1 prologue_end" number

let begin_line_table b =
  section b ".debug_line" (fun () -> label b ".Llo_dwarf_lines")

let address_bytes = function Addr32 -> 4 | Addr64 -> 8

let tag_code = function
  | Compile_unit -> 0x11
  | Base_type -> 0x24
  | Class_type -> 0x02
  | Pointer_type -> 0x0f
  | Member -> 0x0d
  | Inheritance -> 0x1c
  | Subprogram -> 0x2e
  | Variable -> 0x34
  | Formal_parameter -> 0x05

let expression b id location =
  let start = Printf.sprintf ".Llo_dwarf_expr_%d" id in
  line b "  .uleb128 %s_end - %s" start start;
  label b start;
  (match location with
  | Frame_base_offset offset ->
      byte b 0x91;
      line b "  .sleb128 %d" offset
  | Call_frame_cfa -> byte b 0x9c);
  label b (start ^ "_end")

let attribute size = function
  | Name name -> (0x03, 0x08, fun b _ -> string b name)
  | Directory dir -> (0x1b, 0x08, fun b _ -> string b dir)
  | Statement_list -> (0x10, 0x17, fun b _ -> line b "  .long .Llo_dwarf_lines")
  | Byte_size n -> (0x0b, 0x0f, fun b _ -> uleb b n)
  | Encoding value ->
      ( 0x3e,
        0x0b,
        fun b _ -> byte b (match value with Signed -> 0x05 | Boolean -> 0x02) )
  | Type (Type_ref reference) ->
      (0x49, 0x13, fun b _ -> line b "  .long %s - .Llo_dwarf_unit" reference)
  | Member_offset offset -> (0x38, 0x0f, fun b _ -> uleb b offset)
  | Linkage_name name -> (0x6e, 0x08, fun b _ -> string b name)
  | Decl_file -> (0x3a, 0x0b, fun b _ -> byte b 0)
  | Decl_line n -> (0x3b, 0x0f, fun b _ -> uleb b n)
  | Low_pc start ->
      let directive = match size with Addr32 -> ".long" | Addr64 -> ".quad" in
      (0x11, 0x01, fun b _ -> line b "  %s %s" directive start)
  | High_pc_delta { first; last } ->
      (0x12, 0x06, fun b _ -> line b "  .long %s - %s" last first)
  | Frame_base location -> (0x40, 0x18, fun b id -> expression b id location)
  | Location location -> (0x02, 0x18, fun b id -> expression b id location)
  | Artificial value -> (0x34, 0x0c, fun b _ -> byte b (Bool.to_int value))

let unit b size root =
  let abbrevs = Hashtbl.create 16 in
  let order = ref [] in
  let next_attribute = ref 0 in
  let rec entry { tag; label = name; attributes; children } =
    Option.iter (label b) name;
    let attributes = List.map (attribute size) attributes in
    let tag = tag_code tag in
    let has_children = children <> [] in
    let schema =
      (tag, has_children, List.map (fun (a, f, _) -> (a, f)) attributes)
    in
    let id =
      match Hashtbl.find_opt abbrevs schema with
      | Some id -> id
      | None ->
          let id = Hashtbl.length abbrevs + 1 in
          Hashtbl.add abbrevs schema id;
          order := (id, schema) :: !order;
          id
    in
    uleb b id;
    List.iter
      (fun (_, _, emit) ->
        incr next_attribute;
        emit b !next_attribute)
      attributes;
    List.iter entry children;
    if has_children then byte b 0
  in
  section b ".debug_info" (fun () ->
      label b ".Llo_dwarf_unit";
      line b "  .long .Llo_dwarf_unit_end - .Llo_dwarf_header";
      label b ".Llo_dwarf_header";
      line b "  .short 5";
      byte b 1;
      (* DW_UT_compile *)
      byte b (address_bytes size);
      line b "  .long .Llo_dwarf_abbrev";
      entry root;
      label b ".Llo_dwarf_unit_end");
  section b ".debug_abbrev" (fun () ->
      label b ".Llo_dwarf_abbrev";
      List.iter
        (fun (id, (tag, children, attributes)) ->
          uleb b id;
          uleb b tag;
          byte b (Bool.to_int children);
          List.iter
            (fun (name, form) ->
              uleb b name;
              uleb b form)
            attributes;
          byte b 0;
          byte b 0)
        (List.rev !order);
      byte b 0)

let emit b ~target ~file ~directory (source : Debug.t) functions =
  let classes =
    if List.exists (fun (c : Debug.class_) -> c.name = "String") source.classes
    then source.classes
    else
      { Debug.name = "String"; parent = None; fields = []; field_count = 0 }
      :: source.classes
  in
  let classes =
    List.mapi
      (fun index (c : Debug.class_) ->
        (c.name, (Printf.sprintf ".Llo_dwarf_class_%d" index, c)))
      classes
  in
  let class_label name = Option.map fst (List.assoc_opt name classes) in
  let type_attributes = function
    | Debug.Int -> Some (Type (Type_ref ".Llo_dwarf_int"))
    | Bool -> Some (Type (Type_ref ".Llo_dwarf_bool"))
    | Class name ->
        Option.map
          (fun label -> Type (Type_ref (label ^ "_ptr")))
          (class_label name)
  in
  let class_entries (_, (label, (c : Debug.class_))) =
    let inherited =
      Option.bind c.parent class_label
      |> Option.map (fun name ->
          die Inheritance [ Type (Type_ref name); Member_offset 0 ])
      |> Option.to_list
    in
    let fields =
      List.filter_map
        (fun (field : Debug.field) ->
          Option.map
            (fun ty ->
              die Member
                [
                  Name field.name;
                  ty;
                  Member_offset (target.field_offset field.index);
                ])
            (type_attributes field.ty))
        c.fields
    in
    [
      die ~label ~children:(inherited @ fields) Class_type
        [ Name c.name; Byte_size (target.instance_size c.field_count) ];
      die ~label:(label ^ "_ptr") Pointer_type
        [ Byte_size (address_bytes target.address_size); Type (Type_ref label) ];
    ]
  in
  let function_entry { procedure = p; ordinal; locations } =
    let children =
      List.filter_map
        (fun ((v : Debug.variable), offset) ->
          Option.map
            (fun ty ->
              let attributes =
                [
                  Name v.name;
                  Decl_file;
                  Decl_line v.line;
                  ty;
                  Location (Frame_base_offset offset);
                ]
              in
              if v.parameter then
                die Formal_parameter (attributes @ [ Artificial v.artificial ])
              else die Variable attributes)
            (type_attributes v.ty))
        locations
    in
    die ~children Subprogram
      ([
         Name p.name;
         Linkage_name p.linkage;
         Decl_file;
         Decl_line p.line;
         Low_pc p.linkage;
         High_pc_delta { first = p.linkage; last = end_label ordinal };
         Frame_base Call_frame_cfa;
       ]
      @ Option.to_list (Option.bind p.ret type_attributes))
  in
  let children =
    [
      die ~label:".Llo_dwarf_int" Base_type
        [ Name "int"; Byte_size 4; Encoding Signed ];
      die ~label:".Llo_dwarf_bool" Base_type
        [ Name "bool"; Byte_size 1; Encoding Boolean ];
    ]
    @ List.concat_map class_entries classes
    @ List.map function_entry functions
  in
  unit b target.address_size
    (die ~children Compile_unit
       [ Name file; Directory directory; Statement_list ])
