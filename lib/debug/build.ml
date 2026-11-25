module Loir = Liveoak_ir.Loir
module Loc = Liveoak_support.Loc

type location = Frame_offset of int

type target = {
  address_size : Encode.address_size;
  field_offset : int -> int;
  instance_size : int -> int;
}

type global = { name : string; class_name : string; cell : string }

type func = {
  func : Loir.Func.t;
  until : string;
  locate : Loir.var -> location;
}

let class_id name = "class_" ^ name

let type_ref : Loir.Source.ty -> Die.value option = function
  | Int -> Some (Ref "int")
  | Bool -> Some (Ref "bool")
  | Ref name -> Some (Ref ("ptr_" ^ name))
  | Generator -> None

let base id size encoding =
  Die.make ~id Base_type
    [ (Name, String id); (Byte_size, Udata size); (Encoding, Data1 encoding) ]

(* A class type and the pointer type that references to it have. *)
let class_type target name size members =
  [
    Die.make ~id:(class_id name) ~children:members Class_type
      [ (Name, String name); (Byte_size, Udata size) ];
    Die.make ~id:("ptr_" ^ name) Pointer_type
      [
        (Byte_size, Udata (Encode.address_bytes target.address_size));
        (Type, Ref (class_id name));
      ];
  ]

let class_types target (c : Loir.Class.t) =
  let inheritance =
    Option.to_list
      (Option.map
         (fun parent ->
           Die.make Inheritance
             [ (Type, Ref (class_id parent)); (Data_member_location, Udata 0) ])
         c.parent)
  in
  let members =
    List.concat
      (List.mapi
         (fun index (field : Loir.Field.t) ->
           match type_ref field.source with
           | Some ty when field.owner = c.name ->
               [
                 Die.make Member
                   [
                     (Name, String field.name);
                     (Type, ty);
                     (Data_member_location, Udata (target.field_offset index));
                   ];
               ]
           | Some _ | None -> [])
         c.fields)
  in
  class_type target c.name
    (target.instance_size (List.length c.fields))
    (inheritance @ members)

let body ~from ~until =
  [
    (Dw.At.Low_pc, Die.Addr from);
    (High_pc, Length { from; until });
    (Frame_base, Location [ Call_frame_cfa ]);
  ]

let variable { func; locate; _ } index (v : Loir.Source.var) =
  Option.map
    (fun ty ->
      let (Frame_offset offset) = locate v.name in
      let parameter = List.mem_assoc v.name func.params in
      Die.make
        (if parameter then Formal_parameter else Variable)
        ([
           (Dw.At.Name, Die.String v.name);
           (Decl_line, Udata (Loc.line v.line));
           (Type, ty);
           (Location, Location [ Fbreg offset ]);
         ]
        @ if index = 0 then [ (Artificial, Flag true) ] else []))
    (type_ref v.ty)

let global { name; class_name; cell } =
  Die.make Variable
    [
      (Dw.At.Name, Die.String name);
      (Type, Ref ("ptr_" ^ class_name));
      (Location, Location [ Addr cell ]);
    ]

let subprogram ({ func; until; _ } as f) =
  Option.map
    (fun (source : Loir.Source.func) ->
      Die.make
        ~children:(List.filter_map Fun.id (List.mapi (variable f) source.vars))
        Subprogram
        ([
           (Dw.At.Name, Die.String source.name);
           (Decl_file, Data1 0);
           (Decl_line, Udata (Loc.line source.line));
         ]
        @ body ~from:func.name ~until
        @ Option.to_list
            (Option.map
               (fun ty -> (Dw.At.Type, ty))
               (Option.bind source.ret type_ref))
        @ [ (External, Flag false) ]))
    func.source

let unit target ~producer ~file ~directory ~code:(start, end_)
    ~entry:(symbol, until) ~globals classes functions =
  let types =
    [ base "int" 4 Dw.Ate.signed; base "bool" 1 Dw.Ate.boolean ]
    @ class_type target "String" (target.instance_size 0) []
    @ List.concat_map (class_types target) classes
  in
  let main =
    Die.make Subprogram
      (((Dw.At.Name, Die.String "main") :: body ~from:symbol ~until)
      @ [ (Type, Ref "int"); (External, Flag true) ])
  in
  Die.make
    ~children:
      (types @ List.map global globals
      @ List.filter_map subprogram functions
      @ [ main ])
    Compile_unit
    ([
       (Dw.At.Producer, Die.String producer);
       (Language, Data1 Dw.lang_c99);
       (Name, String file);
       (Comp_dir, String directory);
     ]
    @ [
        (Low_pc, Addr start);
        (High_pc, Length { from = start; until = end_ });
        (Stmt_list, Section_offset Encode.line_table);
      ])
