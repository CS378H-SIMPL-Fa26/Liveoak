type address_size = Addr32 | Addr64

let address_bytes = function Addr32 -> 4 | Addr64 -> 8

type abbreviation = {
  code : int;
  tag : Dw.Tag.t;
  children : bool;
  attributes : (Dw.At.t * Dw.Form.t) list;
}

let shape (die : Die.t) =
  ( die.tag,
    die.children <> [],
    List.map
      (fun (attribute, value) -> (attribute, Die.form value))
      die.attributes )

let abbreviations root =
  let rec collect shapes (die : Die.t) =
    let shapes =
      if List.mem (shape die) shapes then shapes else shape die :: shapes
    in
    List.fold_left collect shapes die.children
  in
  List.mapi
    (fun index (tag, children, attributes) ->
      { code = index + 1; tag; children; attributes })
    (List.rev (collect [] root))

let line_table = ".Llo_debug_line"
let abbrev_table = ".Llo_debug_abbrev"
let unit_start = ".Llo_debug_info"
let die_label id = ".Llo_debug_die_" ^ id

let line b fmt =
  Printf.ksprintf
    (fun text ->
      Buffer.add_string b text;
      Buffer.add_char b '\n')
    fmt

let label b name = line b "%s:" name
let byte b value = line b "  .byte %#x" value
let uleb b value = line b "  .uleb128 %#x" value

let asciz b text =
  let quoted = Buffer.create (String.length text) in
  String.iter
    (function
      | ' ' .. '~' as c when c <> '"' && c <> '\\' -> Buffer.add_char quoted c
      | c -> Printf.bprintf quoted "\\%03o" (Char.code c))
    text;
  line b "  .asciz \"%s\"" (Buffer.contents quoted)

let in_section b name emit =
  line b ".pushsection %s,\"\",@progbits" name;
  emit ();
  line b ".popsection"

let line_table_start b =
  in_section b ".debug_line" (fun () -> label b line_table)

let abbreviation_table b abbreviations =
  in_section b ".debug_abbrev" (fun () ->
      label b abbrev_table;
      List.iter
        (fun { code; tag; children; attributes } ->
          uleb b code;
          uleb b (Dw.Tag.code tag);
          byte b (if children then 1 else 0);
          List.iter
            (fun (attribute, form) ->
              uleb b (Dw.At.code attribute);
              uleb b (Dw.Form.code form))
            attributes;
          byte b 0;
          byte b 0)
        abbreviations;
      byte b 0)

let address b ~address_size symbol =
  match address_size with
  | Addr64 -> line b "  .quad %s" symbol
  | Addr32 -> line b "  .long %s" symbol

let value b ~address_size : Die.value -> unit = function
  | String text -> asciz b text
  | Data1 number -> byte b number
  | Udata number -> uleb b number
  | Flag flag -> byte b (if flag then 1 else 0)
  | Addr symbol -> address b ~address_size symbol
  | Length { from; until } -> line b "  .long %s - %s" until from
  | Section_offset name -> line b "  .long %s" name
  | Ref id -> line b "  .long %s - %s" (die_label id) unit_start
  | Location ops ->
      let pieces = Die.location ops in
      let size = function
        | Die.Byte _ -> 1
        | Address _ -> address_bytes address_size
      in
      uleb b (List.fold_left (fun total piece -> total + size piece) 0 pieces);
      List.iter
        (function
          | Die.Byte value -> byte b value
          | Address symbol -> address b ~address_size symbol)
        pieces

let unit b ~address_size root =
  let abbreviations = abbreviations root in
  let code die =
    let shape = shape die in
    (List.find
       (fun { tag; children; attributes; _ } ->
         (tag, children, attributes) = shape)
       abbreviations)
      .code
  in
  abbreviation_table b abbreviations;
  let rec entry (die : Die.t) =
    Option.iter (fun id -> label b (die_label id)) die.id;
    uleb b (code die);
    List.iter (fun (_, v) -> value b ~address_size v) die.attributes;
    if die.children <> [] then (
      List.iter entry die.children;
      byte b 0)
  in
  in_section b ".debug_info" (fun () ->
      label b unit_start;
      line b "  .long %s_end - %s_header" unit_start unit_start;
      label b (unit_start ^ "_header");
      line b "  .short %d" Dw.version;
      byte b Dw.ut_compile;
      byte b (address_bytes address_size);
      line b "  .long %s" abbrev_table;
      entry root;
      label b (unit_start ^ "_end"))
