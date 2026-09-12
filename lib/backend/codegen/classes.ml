module T = Liveoak_sema.Typed_ast
module String_map = Map.Make (String)

type layout = {
  slots : (string * int) list;  (** method name -> vtable index *)
  string_fields : T.Field.t list;
  instance_size : int;
}

type t = layout String_map.t

let layout (c : T.Class.t) =
  {
    slots = List.mapi (fun i (m : T.Method.t) -> (m.target.name, i)) c.methods;
    string_fields = List.filter (fun (f : T.Field.t) -> f.ty = TString) c.fields;
    instance_size =
      (Abi_constants.header_size
      + (4 * List.length c.fields)
      + if c.name = "Output" then 4 else 0);
  }

let of_program classes =
  List.fold_left
    (fun table (c : T.Class.t) -> String_map.add c.name (layout c) table)
    String_map.empty classes

let find table name =
  match String_map.find_opt name table with
  | Some layout -> layout
  | None -> invalid_arg ("Classes: no class " ^ name)

let slot table (target : T.Method_ref.t) =
  List.assoc target.name (find table target.owner).slots

let string_fields table name = (find table name).string_fields
let instance_size table name = (find table name).instance_size
