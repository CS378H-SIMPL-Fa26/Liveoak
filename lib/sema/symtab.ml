open Liveoak_support
open Liveoak_frontend
module SMap = Map.Make (String)
module IMap = Map.Make (Int)

module Binding = struct
  type var_kind = Formal | Local
  type t = { kind : var_kind; slot : int; ty : Ast.ty; loc : Loc.t }

  let create ~kind ~slot ~ty ~loc = { kind; slot; ty; loc }
end

module Method_sig = struct
  type t = { owner : string; formals : Ast.ty list; ret : Ast.ty; loc : Loc.t }

  let create ~owner ~formals ~ret ~loc = { owner; formals; ret; loc }
end

module Field = struct
  type t = { index : int; ty : Ast.ty; loc : Loc.t }

  let create ~index ~ty ~loc = { index; ty; loc }
end

module Constructor_sig = struct
  type t = { formals : Ast.ty list; loc : Loc.t }

  let create ~formals ~loc = { formals; loc }
end

module Method_scope = struct
  type t = Binding.t SMap.t

  let empty = SMap.empty
  let add_binding t ~var_name binding = SMap.add var_name binding t
  let get_binding t ~var_name = SMap.find_opt var_name t

  let get_all t =
    List.sort
      (fun (_, (a : Binding.t)) (_, (b : Binding.t)) -> compare a.slot b.slot)
      (SMap.bindings t)
end

module Delegation = struct
  type t = Sibling of int | Parent of int
end

module Class_scope = struct
  type constructor = {
    signature : Constructor_sig.t;
    scope : Method_scope.t;
    delegation : Delegation.t option;
  }

  type t = {
    parent : string option;
    fields : Field.t SMap.t;
    methods : (Method_sig.t * Method_scope.t) SMap.t;
    method_order : string list;
    constructors : constructor IMap.t;
    constructor_order : int list;
  }

  let empty =
    {
      parent = None;
      fields = SMap.empty;
      methods = SMap.empty;
      method_order = [];
      constructors = IMap.empty;
      constructor_order = [];
    }

  let set_parent t parent = { t with parent = Some parent }
  let get_parent t = t.parent

  let add_field t ~field_name field =
    { t with fields = SMap.add field_name field t.fields }

  let get_field t ~field_name = SMap.find_opt field_name t.fields

  let get_fields t =
    List.sort
      (fun (_, (a : Field.t)) (_, (b : Field.t)) -> compare a.index b.index)
      (SMap.bindings t.fields)

  let add_method t ~name ~signature ~scope =
    {
      t with
      methods = SMap.add name (signature, scope) t.methods;
      method_order =
        (if SMap.mem name t.methods then t.method_order
         else name :: t.method_order);
    }

  let get_method_sig t ~name = Option.map fst (SMap.find_opt name t.methods)
  let get_method_scope t ~name = Option.map snd (SMap.find_opt name t.methods)

  let get_methods t =
    List.map
      (fun name ->
        let sg, sc = SMap.find name t.methods in
        (name, sg, sc))
      (List.rev t.method_order)

  let add_constructor t ~formals ~loc =
    let arity = List.length formals in
    let ctor =
      {
        signature = Constructor_sig.create ~formals ~loc;
        scope = Method_scope.empty;
        delegation = None;
      }
    in
    {
      t with
      constructors = IMap.add arity ctor t.constructors;
      constructor_order =
        (if IMap.mem arity t.constructors then t.constructor_order
         else arity :: t.constructor_order);
    }

  let get_constructor_sig t ~arity =
    Option.map (fun c -> c.signature) (IMap.find_opt arity t.constructors)

  let get_constructor_scope t ~arity =
    Option.map (fun c -> c.scope) (IMap.find_opt arity t.constructors)

  let set_constructor_scope t ~arity scope =
    let ctor = IMap.find arity t.constructors in
    { t with constructors = IMap.add arity { ctor with scope } t.constructors }

  let set_delegation t ~arity target =
    let ctor = IMap.find arity t.constructors in
    {
      t with
      constructors =
        IMap.add arity { ctor with delegation = Some target } t.constructors;
    }

  let get_delegation t ~arity =
    Option.bind (IMap.find_opt arity t.constructors) (fun c -> c.delegation)

  let get_constructors t =
    List.map
      (fun arity ->
        let c = IMap.find arity t.constructors in
        (arity, c.signature, c.scope))
      (List.rev t.constructor_order)
end

module Global = struct
  type t = In | Out | Err

  let name = function In -> "in" | Out -> "out" | Err -> "err"

  let ty = function
    | In -> Ast.TClass "Input"
    | Out | Err -> Ast.TClass "Output"

  let find = function
    | "in" -> Some In
    | "out" -> Some Out
    | "err" -> Some Err
    | _ -> None
end

module Resolved_binding = struct
  type t = Frame of Binding.t | Field of string * Field.t | Global of Global.t
end

type t = { classes : (Loc.t * Class_scope.t) SMap.t; class_order : string list }

let preamble_class owner methods =
  List.fold_left
    (fun sc (name, formals, ret) ->
      Class_scope.add_method sc ~name
        ~signature:(Method_sig.create ~owner ~formals ~ret ~loc:Loc.dummy)
        ~scope:Method_scope.empty)
    Class_scope.empty methods

let empty =
  let input =
    preamble_class "Input"
      Ast.
        [
          ("read_int", [], TInt);
          ("read_bool", [], TBool);
          ("read_string", [], TString);
          ("eof", [], TBool);
        ]
  in
  let output =
    preamble_class "Output"
      Ast.
        [
          ("print_int", [ TInt ], TVoid);
          ("print_bool", [ TBool ], TVoid);
          ("print_string", [ TString ], TVoid);
          ("println", [], TVoid);
        ]
  in
  {
    classes =
      SMap.(
        empty
        |> add "Input" (Loc.dummy, input)
        |> add "Output" (Loc.dummy, output));
    class_order = [ "Output"; "Input" ];
  }

let add_class t ~name ~loc scope =
  {
    classes = SMap.add name (loc, scope) t.classes;
    class_order =
      (if SMap.mem name t.classes then t.class_order else name :: t.class_order);
  }

let get_class t ~name = Option.map snd (SMap.find_opt name t.classes)

let get_classes t =
  List.map
    (fun name ->
      let loc, scope = SMap.find name t.classes in
      (name, loc, scope))
    (List.rev t.class_order)

let ancestors t ~name =
  let rec walk seen name =
    match Option.bind (get_class t ~name) Class_scope.get_parent with
    | Some parent when not (List.mem parent seen) ->
        parent :: walk (parent :: seen) parent
    | Some _ | None -> []
  in
  walk [ name ] name

let find_in_chain t ~owner (f : string -> Class_scope.t -> 'a option) :
    'a option =
  List.find_map
    (fun name -> Option.bind (get_class t ~name) (f name))
    (owner :: ancestors t ~name:owner)

let lookup_instance t ~owner ~scope ~name =
  match Method_scope.get_binding scope ~var_name:name with
  | Some b -> Some (Resolved_binding.Frame b)
  | None -> (
      match
        find_in_chain t ~owner (fun declaring sc ->
            Option.map
              (fun f -> Resolved_binding.Field (declaring, f))
              (Class_scope.get_field sc ~field_name:name))
      with
      | Some _ as field -> field
      | None ->
          Option.map (fun g -> Resolved_binding.Global g) (Global.find name))

let lookup_method t ~owner ~name =
  find_in_chain t ~owner (fun _ sc -> Class_scope.get_method_sig sc ~name)

let subtype t ~sub ~super =
  sub = super || List.mem super (ancestors t ~name:sub)

let join t a b =
  List.find_opt (fun c -> subtype t ~sub:b ~super:c) (a :: ancestors t ~name:a)

let sexp_of_scope scope =
  Sexp.list [ "scope" ]
    (List.map
       (fun (name, (b : Binding.t)) ->
         Sexp.list
           [
             (match b.kind with Formal -> "formal" | Local -> "local");
             string_of_int b.slot;
             name;
             Ast_printer.string_of_ty b.ty;
           ]
           [])
       (Method_scope.get_all scope))

let sexp_of_types types =
  Sexp.list [ "formals" ]
    (List.map (fun ty -> Sexp.Atom (Ast_printer.string_of_ty ty)) types)

let sexp_of_class (name, _, scope) =
  let fields =
    List.map
      (fun (name, (f : Field.t)) ->
        Sexp.list
          [
            "field"; string_of_int f.index; name; Ast_printer.string_of_ty f.ty;
          ]
          [])
      (Class_scope.get_fields scope)
  in
  let methods =
    List.map
      (fun (name, (sg : Method_sig.t), sc) ->
        Sexp.list ~box:V
          [ "method"; sg.owner; name; Ast_printer.string_of_ty sg.ret ]
          [ sexp_of_types sg.formals; sexp_of_scope sc ])
      (Class_scope.get_methods scope)
  in
  let ctors =
    List.map
      (fun (arity, (sg : Constructor_sig.t), sc) ->
        let delegate =
          Option.fold ~none:[]
            ~some:(fun (target : Delegation.t) ->
              let owner, arity =
                match target with
                | Sibling arity -> (name, arity)
                | Parent arity ->
                    (Option.get (Class_scope.get_parent scope), arity)
              in
              [ Sexp.list [ "delegate"; owner; string_of_int arity ] [] ])
            (Class_scope.get_delegation scope ~arity)
        in
        Sexp.list ~box:V
          [ "constructor"; name; string_of_int arity ]
          ([ sexp_of_types sg.formals; sexp_of_scope sc ] @ delegate))
      (Class_scope.get_constructors scope)
  in
  let parent =
    Option.map
      (fun p -> Sexp.list [ "extends"; p ] [])
      (Class_scope.get_parent scope)
  in
  Sexp.list ~box:V [ "class"; name ]
    (Option.to_list parent
    @ [
        Sexp.list ~box:V [ "fields" ] fields;
        Sexp.list ~box:V [ "constructors" ] ctors;
        Sexp.list ~box:V [ "methods" ] methods;
      ])

let dump ppf t =
  Sexp.pp ppf
    (Sexp.list ~box:V [ "symtab" ]
       [
         Sexp.list ~box:V [ "classes" ] (List.map sexp_of_class (get_classes t));
         Sexp.list [ "globals" ]
           (List.map
              (fun g ->
                Sexp.list
                  [ Global.name g; Ast_printer.string_of_ty (Global.ty g) ]
                  [])
              Global.[ In; Out; Err ]);
       ])
