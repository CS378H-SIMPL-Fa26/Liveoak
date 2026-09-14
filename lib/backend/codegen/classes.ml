module T = Liveoak_sema.Typed_ast
module String_map = Map.Make (String)

type layout = {
  fields : T.Field.t list;
  methods : T.Method_ref.t list;
  slots : (string * int) list;
  string_fields : T.Field.t list;
  pointer_offsets : int list;
  instance_size : int;
}

type t = layout String_map.t

let replace_method methods (method_ : T.Method.t) =
  if
    List.exists
      (fun (target : T.Method_ref.t) -> target.name = method_.target.name)
      methods
  then
    List.map
      (fun (target : T.Method_ref.t) ->
        if target.name = method_.target.name then method_.target else target)
      methods
  else methods @ [ method_.target ]

let slots methods =
  List.mapi (fun i (target : T.Method_ref.t) -> (target.name, i)) methods

let layout parent (c : T.Class.t) =
  let fields = parent.fields @ c.fields in
  let methods = List.fold_left replace_method parent.methods c.methods in
  let pointer_offsets =
    List.filter_map
      (fun (f : T.Field.t) ->
        if Abi_constants.is_pointer f.ty then
          Some (Abi_constants.field_offset f.index)
        else None)
      fields
  in
  {
    fields;
    methods;
    slots = slots methods;
    string_fields = List.filter (fun (f : T.Field.t) -> f.ty = TString) fields;
    pointer_offsets;
    instance_size =
      (Abi_constants.header_size
      + (4 * List.length fields)
      + if c.name = "Output" then 4 else 0);
  }

let empty_layout =
  {
    fields = [];
    methods = [];
    slots = [];
    string_fields = [];
    pointer_offsets = [];
    instance_size = Abi_constants.header_size;
  }

let of_program classes =
  let classes =
    List.fold_left
      (fun classes (c : T.Class.t) -> String_map.add c.name c classes)
      String_map.empty classes
  in
  let rec visit layouts name =
    match String_map.find_opt name layouts with
    | Some _ -> layouts
    | None ->
        let class_ = String_map.find name classes in
        let layouts =
          match class_.parent with
          | None -> layouts
          | Some parent -> visit layouts parent
        in
        let parent =
          match class_.parent with
          | None -> empty_layout
          | Some parent -> String_map.find parent layouts
        in
        String_map.add name (layout parent class_) layouts
  in
  List.fold_left
    (fun layouts name -> visit layouts name)
    String_map.empty
    (List.map fst (String_map.bindings classes))

let find table name =
  match String_map.find_opt name table with
  | Some layout -> layout
  | None -> invalid_arg ("Classes: no class " ^ name)

let slot table (target : T.Method_ref.t) =
  List.assoc target.name (find table target.owner).slots

let string_fields table name = (find table name).string_fields
let pointer_offsets table name = (find table name).pointer_offsets
let methods table name = (find table name).methods
let instance_size table name = (find table name).instance_size
