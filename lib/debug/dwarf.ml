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

let build ~target ~file ~directory (source : Debug.t) functions =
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
          Die.make Inheritance
            [ (Type, Ref parent); (Data_member_location, Udata 0) ])
      |> Option.to_list
    in
    let fields =
      List.filter_map
        (fun (field : Debug.field) ->
          Option.map
            (fun ty ->
              Die.make Member
                [
                  (Name, String field.name);
                  (Type, ty);
                  (Data_member_location, Udata (target.field_offset field.index));
                ])
            (type_ref field.ty))
        c.fields
    in
    [
      Die.make ~label ~children:(inherited @ fields) Class_type
        [
          (Name, String c.name);
          (Byte_size, Udata (target.instance_size c.field_count));
        ];
      Die.make ~label:(label ^ "_ptr") Pointer_type
        [
          (Byte_size, Udata (address_bytes target.address_size));
          (Type, Ref label);
        ];
    ]
  in
  let function_entry (p : Debug.procedure) { until; live_ranges; locate; _ } =
    let children =
      List.filter_map
        (fun (v : Debug.variable) ->
          match (type_ref v.ty, locate v.name) with
          | Some ty, Some (Frame_offset offset) when live_ranges <> [] ->
              let attributes =
                [
                  (Dw.At.Name, Die.String v.name);
                  (Decl_file, Data1 0);
                  (Decl_line, Udata v.line);
                  (Type, ty);
                  (Location, Location_list (live_ranges, Frame_offset offset));
                ]
              in
              Some
                (if v.parameter then
                   Die.make Formal_parameter
                     (attributes @ [ (Artificial, Flag v.artificial) ])
                 else Die.make Variable attributes)
          | _ -> None)
        p.variables
    in
    Die.make ~children Subprogram
      (([
          (Name, String p.name);
          (Linkage_name, String p.linkage);
          (Decl_file, Data1 0);
          (Decl_line, Udata p.line);
          (Low_pc, Address p.linkage);
          (High_pc, Delta { first = p.linkage; last = until });
          (Frame_base, Expr Call_frame_cfa);
        ]
         : (Dw.At.t * Die.value) list)
      @ Option.to_list
          (Option.map (fun ty -> (Dw.At.Type, ty)) (Option.bind p.ret type_ref))
      )
  in
  let functions = List.map (fun layout -> (layout.linkage, layout)) functions in
  let children =
    [
      Die.make ~label:".Llo_dwarf_int" Base_type
        [ (Name, String "int"); (Byte_size, Udata 4); (Encoding, Data1 5) ];
      Die.make ~label:".Llo_dwarf_bool" Base_type
        [ (Name, String "bool"); (Byte_size, Udata 1); (Encoding, Data1 2) ];
    ]
    @ List.concat_map class_entries classes
    @ List.filter_map
        (fun (name, procedure) ->
          Option.map (function_entry procedure) (List.assoc_opt name functions))
        source.procedures
  in
  Die.make ~children Compile_unit
    [
      (Name, String file);
      (Producer, String "liveoakc");
      (Comp_dir, String directory);
      (Stmt_list, Sec_offset ".Llo_dwarf_lines");
    ]
