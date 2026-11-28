module L = Liveoak_ir.Loir
module Die = Liveoak_debug.Die
module Dw = Liveoak_debug.Dw
module Encode = Liveoak_debug.Encode
module Build = Liveoak_debug.Build

let check condition message = if not condition then failwith message
let line = Liveoak_support.Loc.of_line

(* Offsets below the frame base are negative, and a byte's seventh bit carries
   the sign. *)
let () =
  let bytes = List.map (fun byte -> Die.Byte byte) in
  check
    (Die.location [ Fbreg (-24) ] = bytes [ Dw.Op.fbreg; 0x68 ])
    "a one-byte negative offset";
  check
    (Die.location [ Fbreg (-128) ] = bytes [ Dw.Op.fbreg; 0x80; 0x7f ])
    "a two-byte negative offset";
  check
    (Die.location [ Fbreg 64 ] = bytes [ Dw.Op.fbreg; 0xc0; 0x00 ])
    "a positive offset whose seventh bit is set";
  check
    (Die.location [ Call_frame_cfa ] = bytes [ Dw.Op.call_frame_cfa ])
    "the frame base";
  check
    (Die.location [ Addr "cell" ] = [ Byte Dw.Op.addr; Address "cell" ])
    "an address the assembler fills in"

(* Entries of the same shape share an abbreviation, whatever their values. *)
let () =
  let variable name extra =
    Die.make Variable ([ (Dw.At.Name, Die.String name) ] @ extra)
  in
  let root =
    Die.make
      ~children:
        [
          variable "a" [];
          variable "this" [ (Artificial, Flag true) ];
          variable "b" [];
        ]
      Compile_unit
      [ (Name, String "x.lo") ]
  in
  match Encode.abbreviations root with
  | [ unit; plain; artificial ] ->
      check (unit.code = 1 && unit.children) "the unit is abbreviation 1";
      check
        (plain.code = 2 && plain.attributes = [ (Name, String) ])
        "a and b share abbreviation 2";
      check
        (artificial.attributes = [ (Name, String); (Artificial, Flag) ])
        "an artificial variable has a shape of its own"
  | _ -> failwith "expected three abbreviations"

let source_var name ty : L.Source.var = { name; ty; line = line 2 }

let program : L.Class.t list * L.Func.t =
  let field owner name ty source : L.Field.t = { owner; name; ty; source } in
  ( [
      {
        name = "Shape";
        parent = None;
        fields = [ field "Shape" "id" TInt Int ];
        vtable = [];
      };
      {
        name = "Square";
        parent = Some "Shape";
        fields =
          [
            field "Shape" "id" TInt Int;
            field "Square" "label" TPtr (Ref "String");
          ];
        vtable = [];
      };
    ],
    {
      name = "lo.user.Square.area";
      params = [ ("this", TPtr); ("scale", TInt) ];
      locals = [ ("total", TInt); ("g", TPtr); ("join$0", TInt) ];
      temps = [];
      generator = None;
      ret = TInt;
      blocks = [];
      source =
        Some
          {
            name = "area";
            line = line 2;
            ret = Some Int;
            vars =
              [
                source_var "this" (Ref "Square");
                source_var "scale" Int;
                source_var "total" Int;
                source_var "g" Generator;
              ];
          };
    } )

let rec find tag name (die : Die.t) =
  if die.tag = tag && List.mem (Dw.At.Name, Die.String name) die.attributes then
    Some die
  else List.find_map (find tag name) die.children

let () =
  let classes, func = program in
  let target : Build.target =
    {
      address_size = Addr64;
      field_offset = (fun index -> 16 + (8 * index));
      instance_size = (fun fields -> 16 + (8 * fields));
    }
  in
  let offsets = [ ("this", -24); ("scale", -32); ("total", -40) ] in
  let root =
    Build.unit target ~producer:"test" ~file:"x.lo" ~directory:"/src"
      ~code:("start", "end") ~entry:("main", "main_end")
      ~globals:[ { name = "out"; class_name = "Output"; cell = "out_cell" } ]
      classes
      [
        {
          func;
          until = "area_end";
          locate = (fun name -> Frame_offset (List.assoc name offsets));
        };
        {
          func = { func with source = None };
          until = "x";
          locate = (fun _ -> assert false);
        };
      ]
  in
  let get tag name =
    match find tag name root with
    | Some die -> die
    | None -> failwith ("no entry for " ^ name)
  in
  let square = get Class_type "Square" in
  check
    (List.map (fun (d : Die.t) -> d.tag) square.children
    = [ Inheritance; Member ])
    "a subclass describes its parent, then only its own fields";
  check
    (List.mem
       (Dw.At.Data_member_location, Die.Udata 24)
       (List.nth square.children 1).attributes)
    "a member's offset counts the header and the inherited fields";
  check
    ((get Class_type "String").children = [])
    "String is a class type with no members";
  let area = get Subprogram "area" in
  check
    (List.map
       (fun (d : Die.t) ->
         (d.tag, List.mem (Dw.At.Artificial, Die.Flag true) d.attributes))
       area.children
    = [ (Formal_parameter, true); (Formal_parameter, false); (Variable, false) ]
    )
    "the receiver, a formal and a local; the generator is left out";
  check
    (List.mem
       (Dw.At.Location, Die.Location [ Fbreg (-40) ])
       (List.nth area.children 2).attributes)
    "a local is found from the frame base";
  check
    (List.mem
       (Dw.At.External, Die.Flag true)
       (get Subprogram "main").attributes)
    "the entry is the one external subprogram";
  check
    ((get Variable "out").attributes
    = [
        (Name, String "out");
        (Type, Ref "ptr_Output");
        (Location, Location [ Addr "out_cell" ]);
      ])
    "a pre-bound name is a reference found at a fixed address";
  check
    (List.length
       (List.filter (fun (d : Die.t) -> d.tag = Subprogram) root.children)
    = 2)
    "a function the compiler made up has no subprogram"

let contains text part =
  let n = String.length part in
  let rec search i =
    i + n <= String.length text && (String.sub text i n = part || search (i + 1))
  in
  search 0

(* The address size sets the unit header, pointer sizes and address forms. *)
let () =
  List.iter
    (fun (address_size, directive) ->
      let bytes = Encode.address_bytes address_size in
      let classes, func = program in
      let target : Build.target =
        {
          address_size;
          field_offset = (fun index -> (2 + index) * bytes);
          instance_size = (fun fields -> (2 + fields) * bytes);
        }
      in
      let root =
        Build.unit target ~producer:"test" ~file:"x.lo" ~directory:"/src"
          ~code:("start", "end") ~entry:("main", "main_end")
          ~globals:
            [ { name = "out"; class_name = "Output"; cell = "out_cell" } ]
          classes
          [
            {
              func;
              until = "area_end";
              locate = (fun _ -> Frame_offset (-bytes));
            };
          ]
      in
      let pointer =
        List.find (fun (d : Die.t) -> d.tag = Pointer_type) root.children
      in
      check
        (List.mem (Dw.At.Byte_size, Die.Udata bytes) pointer.attributes)
        "a pointer is one address wide";
      let b = Buffer.create 4096 in
      Encode.unit b ~address_size root;
      let asm = Buffer.contents b in
      check
        (contains asm
           (Printf.sprintf "  .short 5\n  .byte 0x1\n  .byte %#x\n" bytes))
        "the unit header states the address size";
      check
        (contains asm (Printf.sprintf "  %s lo.user.Square.area\n" directive))
        "a low_pc is one address wide";
      check
        (contains asm
           (Printf.sprintf "  .uleb128 %#x\n  .byte 0x3\n  %s out_cell\n"
              (1 + bytes) directive))
        "an address in a location is one address wide")
    [ (Encode.Addr32, ".long"); (Addr64, ".quad") ]
