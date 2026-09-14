open Liveoak_support
open Liveoak_frontend
module T = Liveoak_sema.Typed_ast
module String_map = Map.Make (String)

type class_ = {
  ancestors : string list;
  fields : T.Field.t list;
  vtable : T.Method_ref.t list;
  methods : T.Method.t list;
  constructors : T.Constructor.t list;
}

type t = { classes : class_ String_map.t; order : string list }

let invariantf fmt =
  Format.kasprintf
    (fun message -> failwith ("layout invariant violated: " ^ message))
    fmt

(* An override takes its parent's slot; a new method the next one. *)
let override vtable (m : T.Method_ref.t) =
  if List.exists (fun (e : T.Method_ref.t) -> e.name = m.name) vtable then
    List.map
      (fun (e : T.Method_ref.t) -> if e.name = m.name then m else e)
      vtable
  else vtable @ [ m ]

(* Parents first, whatever the declaration order, so a class's layout is
   built on its parent's. The inherit pass excluded cycles. *)
let of_program (T.Program classes) =
  let declared =
    List.fold_left
      (fun table (c : T.Class.t) -> String_map.add c.name c table)
      String_map.empty classes
  in
  let rec visit layouts name =
    if String_map.mem name layouts then layouts
    else
      let c =
        match String_map.find_opt name declared with
        | Some c -> c
        | None -> invariantf "class '%s' is not declared" name
      in
      let layouts, parent =
        match c.parent with
        | None -> (layouts, None)
        | Some p ->
            let layouts = visit layouts p in
            (layouts, Some (p, String_map.find p layouts))
      in
      let ancestors, inherited_fields, inherited_vtable =
        match parent with
        | None -> ([], [], [])
        | Some (p, layout) ->
            (p :: layout.ancestors, layout.fields, layout.vtable)
      in
      let fields = inherited_fields @ c.fields in
      List.iteri
        (fun i (f : T.Field.t) ->
          if f.index <> i then
            invariantf "field '%s.%s' has index %d in position %d" f.owner
              f.name f.index i)
        fields;
      let vtable =
        List.fold_left
          (fun vtable (m : T.Method.t) -> override vtable m.target)
          inherited_vtable c.methods
      in
      let unique what names =
        List.iteri
          (fun i n ->
            if List.mem n (List.filteri (fun j _ -> j < i) names) then
              invariantf "class '%s' declares %s '%s' twice" name what n)
          names
      in
      unique "method"
        (List.map (fun (m : T.Method.t) -> m.target.name) c.methods);
      unique "constructor arity"
        (List.map
           (fun (k : T.Constructor.t) ->
             string_of_int (List.length k.target.params))
           c.constructors);
      String_map.add name
        {
          ancestors;
          fields;
          vtable;
          methods = c.methods;
          constructors = c.constructors;
        }
        layouts
  in
  {
    classes =
      List.fold_left
        (fun layouts (c : T.Class.t) -> visit layouts c.name)
        String_map.empty classes;
    order = List.map (fun (c : T.Class.t) -> c.name) classes;
  }

let find t name =
  match String_map.find_opt name t.classes with
  | Some c -> c
  | None -> invariantf "class '%s' has no layout" name

let ancestors t name = (find t name).ancestors
let subtype t ~sub ~super = sub = super || List.mem super (ancestors t sub)
let fields t name = (find t name).fields
let vtable t name = (find t name).vtable

let slot t (m : T.Method_ref.t) =
  let rec go i = function
    | [] -> invariantf "class '%s' has no method '%s'" m.owner m.name
    | (e : T.Method_ref.t) :: rest ->
        if e.name = m.name then i else go (i + 1) rest
  in
  go 0 (vtable t m.owner)

let dispatch t ~runtime_class ~name =
  match
    List.find_opt
      (fun (e : T.Method_ref.t) -> e.name = name)
      (vtable t runtime_class)
  with
  | Some m -> m
  | None -> invariantf "class '%s' has no method '%s'" runtime_class name

let method_body t (m : T.Method_ref.t) =
  match
    List.find_opt
      (fun (d : T.Method.t) -> d.target.name = m.name)
      (find t m.owner).methods
  with
  | Some d -> d
  | None -> invariantf "class '%s' has no method '%s'" m.owner m.name

let constructor_body t (k : T.Constructor_ref.t) =
  let arity = List.length k.params in
  match
    List.find_opt
      (fun (d : T.Constructor.t) -> List.length d.target.params = arity)
      (find t k.owner).constructors
  with
  | Some d -> d
  | None -> invariantf "class '%s' has no constructor of arity %d" k.owner arity

let entry t =
  let main = find t "Main" in
  let constructor =
    match
      List.find_opt
        (fun (d : T.Constructor.t) -> d.target.params = [])
        main.constructors
    with
    | Some d -> d.target
    | None -> invariantf "Main has no zero-argument constructor"
  in
  ( constructor,
    (method_body t { owner = "Main"; name = "main"; params = []; ret = TInt })
      .target )

let sexp_of_class t name =
  let c = find t name in
  let ty = Ast_printer.string_of_ty in
  Sexp.list ~box:V [ "class"; name ]
    [
      Sexp.list ("ancestors" :: c.ancestors) [];
      Sexp.list ~box:V [ "fields" ]
        (List.map
           (fun (f : T.Field.t) ->
             Sexp.list
               [ "field"; string_of_int f.index; f.owner; f.name; ty f.ty ]
               [])
           c.fields);
      Sexp.list ~box:V [ "vtable" ]
        (List.mapi
           (fun i (m : T.Method_ref.t) ->
             Sexp.list [ "slot"; string_of_int i; m.owner; m.name ] [])
           c.vtable);
      Sexp.list ~box:V [ "constructors" ]
        (List.map
           (fun (k : T.Constructor.t) ->
             Sexp.list ("constructor" :: List.map ty k.target.params) [])
           c.constructors);
    ]

let dump ppf t =
  Sexp.pp ppf
    (Sexp.list ~box:V [ "layout" ] (List.map (sexp_of_class t) t.order))

(* The pass cannot reject a program; a crash here means the typechecker's
   output broke a promise, which the type-check sentinel reports. *)
let pass : (T.t, T.t * t) Pass.t =
  Pass.make ~name:"layout" ~sentinel:Error_code.E_TYPE_CHECK_OTHER
    ~pp:(fun ppf (_, layout) -> dump ppf layout)
    ~pp_in:T.dump
    (fun program -> (program, of_program program))
