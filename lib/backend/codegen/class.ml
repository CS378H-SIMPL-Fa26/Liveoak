open Wasm
module T = Liveoak_sema.Typed_ast

let declarations (c : T.Class.t) =
  List.map
    (fun (m : T.Method.t) ->
      Decl.Functype
        ( Abi.method_symbol ~owner:c.name m.target.name,
          Abi.signature_of m.target ))
    c.methods
  @ List.map
      (fun (k : T.Constructor.t) ->
        let arity = List.length k.formals in
        Decl.Functype
          ( Abi.constructor_symbol ~owner:c.name arity,
            { params = 1 + arity; results = 0 } ))
      c.constructors

let functions classes literals (c : T.Class.t) =
  List.map (Method.emit classes literals ~owner:c.name) c.methods
  @ List.map (Constructor.emit classes literals ~owner:c.name) c.constructors

let data table (c : T.Class.t) =
  let pointer_offsets =
    List.filter_map
      (fun (f : T.Field.t) ->
        if Abi.is_pointer f.ty then Some (Abi.field_offset f.index) else None)
      c.fields
  in
  let vtable =
    List.map
      (fun (m : T.Method.t) -> Abi.method_symbol ~owner:c.name m.target.name)
      c.methods
  in
  let rodata symbol contents = { Data.symbol; section = Rodata; contents } in
  [
    rodata (Abi.name_symbol c.name) [ Ascii c.name; Byte 0 ];
    rodata
      (Abi.pointers_symbol c.name)
      (List.map (fun o -> Data.Int32 o) pointer_offsets);
    rodata (Abi.vtable_symbol c.name)
      (List.map (fun m -> Data.Address m) vtable);
    rodata (Abi.class_symbol c.name)
      [
        Address (Abi.name_symbol c.name);
        Int32 (String.length c.name);
        Int32 0;
        Int32 (Classes.instance_size table c.name);
        Address (Abi.pointers_symbol c.name);
        Int32 (List.length pointer_offsets);
        Int32 (List.length vtable);
        Address (Abi.vtable_symbol c.name);
      ];
  ]
