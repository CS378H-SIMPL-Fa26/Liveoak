module Dwarf = Liveoak_debug.Dwarf
module Cfi = Liveoak_debug.Cfi
module Debug = Liveoak_ir.Loir.Debug

let contains text expected =
  let n = String.length expected in
  let rec search i =
    i + n <= String.length text
    && (String.sub text i n = expected || search (i + 1))
  in
  search 0

let check_address_size size width address_directive =
  let b = Buffer.create 256 in
  let target =
    {
      Dwarf.address_size = size;
      instance_size = (fun count -> width * (count + 2));
      field_offset = (fun index -> width * (index + 2));
    }
  in
  let procedure : Debug.procedure =
    { name = "f"; linkage = "f"; line = 1; ret = None; variables = [] }
  in
  Dwarf.emit b ~target ~file:"test.lo" ~directory:"."
    { Debug.classes = []; procedures = [] }
    [ { Dwarf.procedure; ordinal = 0; locations = [] } ];
  let asm = Buffer.contents b in
  assert (
    contains asm (Printf.sprintf "  .short 5\n  .byte 0x1\n  .byte %#x\n" width));
  let rec pointer_width = function
    | ".Llo_dwarf_class_0_ptr:" :: _abbrev :: size :: _ -> size
    | _ :: rest -> pointer_width rest
    | [] -> failwith "missing pointer DIE"
  in
  assert (
    pointer_width (String.split_on_char '\n' asm)
    = Printf.sprintf "  .uleb128 %d" width);
  assert (contains asm ("  " ^ address_directive ^ " f\n"))

let () =
  check_address_size Addr32 4 ".long";
  check_address_size Addr64 8 ".quad";
  let b = Buffer.create 128 in
  let frame =
    {
      Cfi.register_name = Int.to_string;
      stack_pointer = 4;
      frame_pointer = 5;
      word_size = 4;
    }
  in
  List.iter (Cfi.state b frame)
    [ Entry; Frame_pointer_saved; Frame_established; Entry ];
  assert (
    Buffer.contents b
    = ".cfi_def_cfa 4, 4\n\
       .cfi_restore 5\n\
       .cfi_def_cfa 4, 8\n\
       .cfi_offset 5, -8\n\
       .cfi_def_cfa 5, 8\n\
       .cfi_offset 5, -8\n\
       .cfi_def_cfa 4, 4\n\
       .cfi_restore 5\n")
