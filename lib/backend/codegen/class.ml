open Wasm
module T = Liveoak_sema.Typed_ast
module Layout = Liveoak_ir.Layout

let functions layout literals (c : T.Class.t) =
  List.map (Method.emit layout literals ~owner:c.name) c.methods
  @ List.map (Constructor.emit layout literals ~owner:c.name) c.constructors

let data layout (c : T.Class.t) =
  let pointer_offsets = Abi_constants.pointer_offsets layout c.name in
  let vtable =
    List.map
      (fun (target : T.Method_ref.t) ->
        Abi_constants.method_symbol ~owner:target.owner target.name)
      (Layout.vtable layout c.name)
  in
  let parent =
    match c.parent with
    | None -> Data.Int32 0
    | Some name -> Data.Address (Abi_constants.class_symbol name)
  in
  let rodata symbol contents = { Data.symbol; section = Rodata; contents } in
  [
    rodata (Abi_constants.name_symbol c.name) [ Ascii c.name; Byte 0 ];
    rodata
      (Abi_constants.pointers_symbol c.name)
      (List.map (fun o -> Data.Int32 o) pointer_offsets);
    rodata
      (Abi_constants.vtable_symbol c.name)
      (List.map (fun m -> Data.Address m) vtable);
    rodata
      (Abi_constants.class_symbol c.name)
      [
        Address (Abi_constants.name_symbol c.name);
        Int32 (String.length c.name);
        parent;
        Int32 (Abi_constants.instance_size layout c.name);
        Address (Abi_constants.pointers_symbol c.name);
        Int32 (List.length pointer_offsets);
        Int32 (List.length vtable);
        Address (Abi_constants.vtable_symbol c.name);
      ];
  ]
