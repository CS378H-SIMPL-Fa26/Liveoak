open Liveoak_support
open Liveoak_frontend
module T = Dast
module String_map = Map.Make (String)

type class_ = {
  ancestors : string list;
  fields : T.Field.t list;
  vtable : T.Method_ref.t list;
  methods : T.Method.t list;
  constructors : T.Constructor.t list;
}

type t = {
  classes : class_ String_map.t;
  order : string list;
  literals : string list;
}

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

(* The strings a class's code names: its string literals and, for the
   null-receiver abort, the name of every method it calls. *)
let rec literals_of_expr (e : T.Expr.t) =
  match e.desc with
  | Lit (LString "") -> [] (* the runtime's LO_EMPTY_STRING *)
  | Lit (LString s) -> [ s ]
  | Lit (LInt _ | LBool _) | Var _ | This | Null -> []
  | New (_, actuals) -> List.concat_map literals_of_expr actuals
  | MethodCall { receiver; target; actuals; _ } ->
      target.name :: List.concat_map literals_of_expr (receiver :: actuals)
  | Unary (_, x) -> literals_of_expr x
  | Binary (_, l, r) -> literals_of_expr l @ literals_of_expr r
  | Prim (_, operands) -> List.concat_map literals_of_expr operands
  | Resume (g, sent) ->
      List.concat_map literals_of_expr (g :: Option.to_list sent)
  | Is_done g -> literals_of_expr g
  | Cond (c, a, b) ->
      literals_of_expr c @ literals_of_expr a @ literals_of_expr b

let rec literals_of_stmt (s : T.Stmt.t) =
  match s.desc with
  | Assign (_, e) | Return e | Yield e | Receive (_, e) -> literals_of_expr e
  | CallStmt { receiver; target; actuals; _ } ->
      target.name :: List.concat_map literals_of_expr (receiver :: actuals)
  | If (c, yes, no) ->
      literals_of_expr c @ literals_of_block yes @ literals_of_block no
  | While (c, body) -> literals_of_expr c @ literals_of_block body
  | Break | Skip -> []

and literals_of_block b = List.concat_map literals_of_stmt (Nonempty.to_list b)

let literals_of_class (c : T.Class.t) =
  List.concat_map
    (fun (m : T.Method.t) ->
      match m.body with Source b -> literals_of_block b | Intrinsic _ -> [])
    c.methods
  @ List.concat_map
      (fun (k : T.Constructor.t) ->
        Option.fold ~none:[]
          ~some:(fun (d : T.Constructor.delegation) ->
            List.concat_map literals_of_expr d.actuals)
          k.delegate
        @ List.concat_map literals_of_stmt k.body)
      c.constructors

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
    literals =
      List.sort_uniq compare (List.concat_map literals_of_class classes);
  }

let find t name =
  match String_map.find_opt name t.classes with
  | Some c -> c
  | None -> invariantf "class '%s' has no layout" name

let literals t = t.literals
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
    (method_body t { owner = "Main"; name = "main"; params = []; ret = Ty.Int })
      .target )

let sexp_of_class t name =
  let c = find t name in
  let ty = Ty.to_string in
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
    (Sexp.list ~box:V [ "layout" ]
       (List.map (sexp_of_class t) t.order
       @ [
           Sexp.list ~box:V [ "literals" ]
             (List.map
                (fun s -> Sexp.list [ Printf.sprintf "%S" s ] [])
                t.literals);
         ]))

(* The pass cannot reject a program; a crash here means the typechecker's
   output broke a promise, a compiler bug. *)
let pass : (T.t, T.t * t) Pass.t =
  Pass.make ~name:"layout" ~sentinel:Error_code.E_INTERNAL
    ~pp:(fun ppf (_, layout) -> dump ppf layout)
    ~pp_in:T.dump
    (fun program -> (program, of_program program))
