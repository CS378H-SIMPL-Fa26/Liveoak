module Debug = Liveoak_ir.Loir.Debug

type address_size = Addr32 | Addr64

type target = {
  address_size : address_size;
  instance_size : int -> int;
  field_offset : int -> int;
}

type location = Frame_offset of int

type function_layout = {
  linkage : Liveoak_ir.Loir.symbol;
  until : string;
  live_ranges : Die.address_range list;
  locate : Liveoak_ir.Loir.var -> location option;
}

let body_label ordinal = Printf.sprintf ".Llo_dwarf_body_%d" ordinal
let frame_end_label ordinal = Printf.sprintf ".Llo_dwarf_frame_end_%d" ordinal
let stubs_label ordinal = Printf.sprintf ".Llo_dwarf_stubs_%d" ordinal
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

let expression b ?(suffix = "") id (location : Die.expression) =
  let start = Printf.sprintf ".Llo_dwarf_expr_%d_%s" id suffix in
  line b "  .uleb128 %s_end - %s" start start;
  label b start;
  (match location with
  | Frame_offset offset ->
      byte b 0x91;
      line b "  .sleb128 %d" offset
  | Call_frame_cfa -> byte b 0x9c);
  label b (start ^ "_end")

let address b size symbol =
  line b "  %s %s"
    (match size with Addr32 -> ".long" | Addr64 -> ".quad")
    symbol

let location_label id = Printf.sprintf ".Llo_dwarf_list_%d" id

let value b size id (value : Die.value) =
  match value with
  | String text -> string b text
  | Sec_offset symbol -> line b "  .long %s" symbol
  | Udata n -> uleb b n
  | Data1 n -> byte b n
  | Ref reference -> line b "  .long %s - .Llo_dwarf_unit" reference
  | Address symbol -> address b size symbol
  | Location_list _ -> line b "  .long %s" (location_label id)
  | Delta { first; last } -> line b "  .long %s - %s" last first
  | Expr location -> expression b id location
  | Flag flag -> byte b (Bool.to_int flag)

type abbreviation = { code : int; shape : Die.shape }

let emit_unit b size root =
  let codes = Hashtbl.create 16 in
  let abbreviations = ref [] in
  let rec collect entry =
    let shape = Die.shape entry in
    if not (Hashtbl.mem codes shape) then (
      let code = Hashtbl.length codes + 1 in
      Hashtbl.add codes shape code;
      abbreviations := { code; shape } :: !abbreviations);
    List.iter collect entry.Die.children
  in
  collect root;
  let next_attribute = ref 0 in
  let locations = ref [] in
  let rec entry (die : Die.t) =
    Option.iter (label b) die.label;
    uleb b (Hashtbl.find codes (Die.shape die));
    List.iter
      (fun (_, data) ->
        incr next_attribute;
        (match data with
        | Die.Location_list (ranges, expr) ->
            locations := (!next_attribute, ranges, expr) :: !locations
        | _ -> ());
        value b size !next_attribute data)
      die.attributes;
    List.iter entry die.children;
    if die.children <> [] then byte b 0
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
        (fun { code; shape } ->
          uleb b code;
          uleb b (Dw.Tag.code shape.tag);
          byte b (Bool.to_int shape.children);
          List.iter
            (fun (name, form) ->
              uleb b (Dw.At.code name);
              uleb b (Dw.Form.code form))
            shape.attributes;
          byte b 0;
          byte b 0)
        (List.rev !abbreviations);
      byte b 0);
  if !locations <> [] then
    section b ".debug_loclists" (fun () ->
        line b "  .long .Llo_dwarf_loc_end - .Llo_dwarf_loc_header";
        label b ".Llo_dwarf_loc_header";
        line b "  .short 5";
        byte b (address_bytes size);
        byte b 0;
        (* segment selector size *)
        line b "  .long 0";
        (* entries use section offsets, not indices *)
        List.iter
          (fun (id, ranges, expr) ->
            label b (location_label id);
            List.iteri
              (fun index (range : Die.address_range) ->
                byte b 0x07;
                (* DW_LLE_start_end *)
                address b size range.first;
                address b size range.last;
                (* Each expression needs distinct length labels. *)
                expression b ~suffix:(string_of_int index) id expr)
              ranges;
            byte b 0) (* DW_LLE_end_of_list *)
          (List.rev !locations);
        label b ".Llo_dwarf_loc_end")

type fixup =
  | Fixed of Die.value
  | Address_size
  | Instance_size of int
  | Field_offset of int
  | Function_range of Liveoak_ir.Loir.symbol
  | Stack_location of Liveoak_ir.Loir.symbol * Liveoak_ir.Loir.var

type entry_template = {
  tag : Dw.Tag.t;
  label : string option;
  attributes : (Dw.At.t * fixup) list;
  children : entry_template list;
}

type template = {
  unit_attributes : (Dw.At.t * Die.value) list;
  entries : entry_template list;
}

let template ?label ?(children = []) ?(fixups = []) tag attributes =
  let attributes =
    List.map (fun (name, value) -> (name, Fixed value)) attributes @ fixups
  in
  { tag; label; attributes; children }

let prepare ~file ~directory (source : Debug.t) =
  let open Dw.At in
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
  let type_ref : Debug.ty -> Die.value option = function
    | Int -> Some (Ref ".Llo_dwarf_int")
    | Bool -> Some (Ref ".Llo_dwarf_bool")
    | Class name ->
        Option.map (fun label -> Die.Ref (label ^ "_ptr")) (class_label name)
  in
  let class_entries (_, (label, (c : Debug.class_))) =
    let inherited =
      Option.bind c.parent class_label
      |> Option.map (fun parent ->
          template Inheritance
            [ (Type, Ref parent); (Data_member_location, Udata 0) ])
      |> Option.to_list
    in
    let fields =
      List.filter_map
        (fun (field : Debug.field) ->
          Option.map
            (fun ty ->
              template
                ~fixups:
                  [ (Dw.At.Data_member_location, Field_offset field.index) ]
                Member
                [ (Name, String field.name); (Type, ty) ])
            (type_ref field.ty))
        c.fields
    in
    [
      template ~label ~children:(inherited @ fields)
        ~fixups:[ (Byte_size, Instance_size c.field_count) ]
        Class_type
        [ (Name, String c.name) ];
      {
        tag = Pointer_type;
        label = Some (label ^ "_ptr");
        children = [];
        attributes = [ (Byte_size, Address_size); (Type, Fixed (Ref label)) ];
      };
    ]
  in
  let function_entry (_, (p : Debug.procedure)) =
    let children =
      List.filter_map
        (fun (v : Debug.variable) ->
          Option.map
            (fun ty ->
              let attrs =
                [
                  (Dw.At.Name, Fixed (Die.String v.name));
                  (Decl_file, Fixed (Data1 0));
                  (Decl_line, Fixed (Udata v.line));
                  (Type, Fixed ty);
                  (Location, Stack_location (p.linkage, v.name));
                ]
              in
              let tag, attributes =
                if v.parameter then
                  ( Dw.Tag.Formal_parameter,
                    attrs @ [ (Artificial, Fixed (Flag v.artificial)) ] )
                else (Dw.Tag.Variable, attrs)
              in
              { tag; attributes; label = None; children = [] })
            (type_ref v.ty))
        p.variables
    in
    {
      tag = Subprogram;
      label = None;
      children;
      attributes =
        [
          (Name, Fixed (String p.name));
          (Linkage_name, Fixed (String p.linkage));
          (Decl_file, Fixed (Data1 0));
          (Decl_line, Fixed (Udata p.line));
          (Low_pc, Fixed (Address p.linkage));
          (High_pc, Function_range p.linkage);
          (Frame_base, Fixed (Expr Call_frame_cfa));
        ]
        @ Option.to_list
            (Option.map
               (fun ty -> (Dw.At.Type, Fixed ty))
               (Option.bind p.ret type_ref));
    }
  in
  let children =
    [
      template ~label:".Llo_dwarf_int" Base_type
        [ (Name, String "int"); (Byte_size, Udata 4); (Encoding, Data1 5) ];
      template ~label:".Llo_dwarf_bool" Base_type
        [ (Name, String "bool"); (Byte_size, Udata 1); (Encoding, Data1 2) ];
    ]
    @ List.concat_map class_entries classes
    @ List.map function_entry source.procedures
  in
  {
    entries = children;
    unit_attributes =
      [
        (Name, String file);
        (Producer, String "liveoakc");
        (Comp_dir, String directory);
        (Stmt_list, Sec_offset ".Llo_dwarf_lines");
      ];
  }

let resolve ~target functions root =
  let layouts = Hashtbl.create (List.length functions) in
  List.iter
    (fun layout -> Hashtbl.replace layouts layout.linkage layout)
    functions;
  let value : fixup -> Die.value option = function
    | Fixed value -> Some value
    | Address_size -> Some (Udata (address_bytes target.address_size))
    | Instance_size count -> Some (Udata (target.instance_size count))
    | Field_offset index -> Some (Udata (target.field_offset index))
    | Function_range linkage ->
        Option.map
          (fun layout -> Die.Delta { first = linkage; last = layout.until })
          (Hashtbl.find_opt layouts linkage)
    | Stack_location (linkage, var) ->
        Option.bind (Hashtbl.find_opt layouts linkage) (fun layout ->
            match (layout.live_ranges, layout.locate var) with
            | (_ :: _ as ranges), Some (Frame_offset offset) ->
                Some (Die.Location_list (ranges, Frame_offset offset))
            | _ -> None)
  in
  let rec attributes = function
    | [] -> Some []
    | (name, fixup) :: rest ->
        Option.bind (value fixup) (fun value ->
            Option.map (fun attrs -> (name, value) :: attrs) (attributes rest))
  in
  let rec children entries = List.filter_map entry entries
  and entry { tag; label; attributes = attrs; children = entries } =
    Option.map
      (fun attributes ->
        Die.make ?label ~children:(children entries) tag attributes)
      (attributes attrs)
  in
  Die.make ~children:(children root.entries) Compile_unit root.unit_attributes
