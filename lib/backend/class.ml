(* A class contributes its methods and constructors to the text section and
   its name, pointer offsets, vtable and descriptor to the data. *)

module T = Liveoak_sema.Typed_ast
open Asm

let functions classes strings (c : T.Class.t) =
  String.concat ""
    (List.map (Method.emit classes strings ~owner:c.name) c.methods)
  ^ String.concat ""
      (List.map (Constructor.emit classes strings ~owner:c.name) c.constructors)

let signatures (c : T.Class.t) =
  List.map
    (fun (m : T.Method.t) ->
      let params, results = Abi.signature_of m.target in
      functype (Abi.method_symbol ~owner:c.name m.target.name) ~params ~results)
    c.methods
  @ List.map
      (fun (k : T.Constructor.t) ->
        let arity = List.length k.formals in
        functype
          (Abi.constructor_symbol ~owner:c.name arity)
          ~params:(1 + arity) ~results:0)
      c.constructors

let data (c : T.Class.t) =
  let pointer_offsets =
    List.filter_map
      (fun (f : T.Field.t) ->
        if Abi.is_pointer f.ty then
          Some (Int.to_string (Abi.field_offset f.index))
        else None)
      c.fields
  in
  let vtable =
    List.map
      (fun (m : T.Method.t) -> Abi.method_symbol ~owner:c.name m.target.name)
      c.methods
  in
  data_block ~section:"rodata" (Abi.name_symbol c.name)
    ~size:(String.length c.name + 1)
    [ Printf.sprintf ".ascii %S" c.name; ".int8 0" ]
  ^ data_block ~section:"rodata"
      (Abi.pointers_symbol c.name)
      ~size:(4 * List.length pointer_offsets)
      (int32s pointer_offsets)
  ^ data_block ~section:"rodata" (Abi.vtable_symbol c.name)
      ~size:(4 * List.length vtable)
      (int32s vtable)
  ^ data_block ~section:"rodata" (Abi.class_symbol c.name)
      ~size:Abi.descriptor_size
      (int32s
         [
           Abi.name_symbol c.name;
           Int.to_string (String.length c.name);
           "0";
           Int.to_string (Classes.instance_size c);
           Abi.pointers_symbol c.name;
           Int.to_string (List.length pointer_offsets);
           Int.to_string (List.length vtable);
           Abi.vtable_symbol c.name;
         ])
