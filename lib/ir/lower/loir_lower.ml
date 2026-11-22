open Loir
open Operand
open Instr
open Terminator
open Loir_builder
open Core.Result.Let_syntax
module T = Dast

let lower_vars = List.map (fun (v : T.Var.t) -> (v.name, lower_ty v.ty))

let lower_method ~debug layout (method_ : T.Method.t) =
  match (method_.body, method_.target.ret) with
  | Intrinsic _, _ -> Ok None
  (* Lowered as an ordinary method, the body would run eagerly. *)
  | Source _, Liveoak_frontend.Ty.Gen _ ->
      Lower_expr.unsupported_generator ~loc:method_.loc
  | Source body, _ ->
      let name = Symbols.method_ method_.target in
      let builder = create layout ~name in
      let%bind builder = Runtime.Initialize.locals builder method_.locals in
      let%bind builder = Lower_stmt.block ~debug builder None body in
      let ret = lower_ty method_.target.ret in
      let%bind builder =
        if not (is_open builder) then Ok builder
        else if ret = TVoid then terminate builder (Ret None)
        else Error Lower_error.Non_void_fall_through
      in
      let%bind func =
        finish builder
          ~params:(("this", TPtr) :: lower_vars method_.formals)
          ~locals:(lower_vars method_.locals)
          ~ret ~line:method_.loc
      in
      Ok (Some func)

let lower_constructor ~debug layout (constructor : T.Constructor.t) =
  let name = Symbols.constructor constructor.target in
  let builder = create layout ~name in
  let%bind builder = Runtime.Initialize.locals builder constructor.locals in
  let%bind builder =
    match constructor.delegate with
    | None -> Ok builder
    | Some (delegation : T.Constructor.delegation) ->
        let%bind builder = Lower_stmt.mark ~debug builder delegation.loc in
        let%bind builder, actuals =
          Lower_expr.lower_list builder delegation.actuals
        in
        emit builder
          (Call
             {
               dest = None;
               callee = Symbols.constructor delegation.target;
               args = Var "this" :: actuals;
             })
  in
  let%bind builder =
    Lower_stmt.lower_list ~debug builder None constructor.body
  in
  let%bind builder =
    if is_open builder then terminate builder (Ret None) else Ok builder
  in
  finish builder
    ~params:(("this", TPtr) :: lower_vars constructor.formals)
    ~locals:(lower_vars constructor.locals)
    ~ret:TVoid ~line:constructor.loc

let lower_start layout =
  let constructor, method_ = Layout.entry layout in
  let builder = create layout ~name:Symbols.start in
  let%bind builder, object_ = Lower_expr.lower_new builder constructor [] in
  let builder, result = fresh_temp builder TInt in
  let%bind builder =
    emit builder
      (Call
         {
           dest = Some result;
           callee = Symbols.method_ method_;
           args = [ object_ ];
         })
  in
  let%bind builder = terminate builder (Ret (Some (Temp result))) in
  finish builder ~params:[] ~locals:[] ~ret:TInt ~line:Liveoak_support.Loc.dummy

let lower_class layout (c : T.Class.t) : Class.t =
  {
    name = c.name;
    parent = c.parent;
    fields =
      List.map
        (fun (f : T.Field.t) ->
          { Field.owner = f.owner; name = f.name; ty = lower_ty f.ty })
        (Layout.fields layout c.name);
    vtable =
      List.map
        (fun (m : T.Method_ref.t) ->
          { Method_ref.owner = m.owner; name = m.name })
        (Layout.vtable layout c.name);
  }

let lower_class_functions ~debug layout (class_ : T.Class.t) =
  let%bind methods =
    Core.Result.all (List.map (lower_method ~debug layout) class_.methods)
  in
  let%bind constructors =
    Core.Result.all
      (List.map (lower_constructor ~debug layout) class_.constructors)
  in
  Ok (List.filter_map Fun.id methods @ constructors)

let debug_type : Liveoak_frontend.Ty.t -> Debug.ty option = function
  | Int -> Some Debug.Int
  | Bool -> Some Debug.Bool
  | String -> Some (Debug.Class "String")
  | Class name -> Some (Debug.Class name)
  | Null | Void | Gen _ -> None

let debug_variable ~parameter (v : T.Var.t) =
  Option.map
    (fun ty ->
      {
        Debug.name = v.name;
        ty;
        line = Liveoak_support.Loc.line v.loc;
        parameter;
        artificial = false;
      })
    (debug_type v.ty)

let debug_metadata classes layout : Debug.t =
  let procedures (c : T.Class.t) =
    let make ~name ~linkage ~loc ~ret formals locals =
      let line = Liveoak_support.Loc.line loc in
      let receiver : Debug.variable =
        {
          name = "this";
          ty = Debug.Class c.name;
          line;
          parameter = true;
          artificial = true;
        }
      in
      let variables =
        receiver
        :: (List.filter_map (debug_variable ~parameter:true) formals
           @ List.filter_map (debug_variable ~parameter:false) locals)
      in
      (linkage, { Debug.name; linkage; line; ret = debug_type ret; variables })
    in
    let methods =
      List.filter_map
        (fun (m : T.Method.t) ->
          match m.body with
          | Intrinsic _ -> None
          | Source _ ->
              Some
                (make ~name:m.target.name ~linkage:(Symbols.method_ m.target)
                   ~loc:m.loc ~ret:m.target.ret m.formals m.locals))
        c.methods
    in
    let constructors =
      List.map
        (fun (ctor : T.Constructor.t) ->
          make ~name:c.name
            ~linkage:(Symbols.constructor ctor.target)
            ~loc:ctor.loc ~ret:Liveoak_frontend.Ty.Void ctor.formals ctor.locals)
        c.constructors
    in
    methods @ constructors
  in
  {
    classes =
      List.map
        (fun (c : T.Class.t) ->
          let fields =
            List.filter_map
              (fun (field : T.Field.t) ->
                Option.map
                  (fun ty ->
                    { Debug.name = field.name; ty; index = field.index })
                  (debug_type field.ty))
              c.fields
          in
          {
            Debug.name = c.name;
            parent = c.parent;
            fields;
            field_count = List.length (Layout.fields layout c.name);
          })
        classes;
    procedures = List.concat_map procedures classes;
  }

let lower ?(debug = false) (T.Program classes) layout =
  let%bind per_class =
    Core.Result.all (List.map (lower_class_functions ~debug layout) classes)
  in
  let%bind start = lower_start layout in
  Ok
    {
      classes = List.map (lower_class layout) classes;
      literals = Layout.literals layout;
      functions = List.concat per_class @ [ start ];
      debug = (if debug then Some (debug_metadata classes layout) else None);
    }

(* Every lowering error is a compiler bug, never a fault in the program. *)
let pass_for ~debug : (Dast.t * Layout.t, Loir.t) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"lower"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:Loir_print.pp
    ~pp_in:(fun ppf (_, layout) -> Layout.dump ppf layout)
    (fun (program, layout) ->
      match lower ~debug program layout with
      | Ok ir -> ir
      | Error error ->
          Liveoak_support.Diag.errorf ~code:E_INTERNAL
            "LOIR lowering invariant: %s"
            (Lower_error.to_string error))

let pass = pass_for ~debug:false
let debug_pass = pass_for ~debug:true
