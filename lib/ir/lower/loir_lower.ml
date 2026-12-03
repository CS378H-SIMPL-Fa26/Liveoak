open Loir
open Operand
open Instr
open Terminator
open Loir_builder
open Core.Result.Let_syntax
module T = Dast

let lower_vars = List.map (fun (v : T.Var.t) -> (v.name, lower_ty v.ty))

let source ~name ~owner ~loc ~ret formals locals : Source.func =
  let var (v : T.Var.t) : Source.var =
    { name = v.name; ty = source_ty v.ty; line = v.loc }
  in
  {
    name;
    line = loc;
    ret =
      (match ret with
      | Liveoak_frontend.Ty.Void -> None
      | ty -> Some (source_ty ty));
    vars =
      { name = "this"; ty = Ref owner; line = loc }
      :: List.map var (formals @ locals);
  }

(* A generator method lowers to a body that suspends, and returns the yielded
   type rather than the generator: the generator pass turns the body into the
   resume function and leaves a factory under the method's own symbol. *)
let generator_spec (method_ : T.Method.t) =
  match method_.target.ret with
  | Liveoak_frontend.Ty.Gen { input; output } ->
      let default =
        match Runtime.Initialize.default_value output with
        | Some value -> value
        | None -> Null
      in
      ( Some
          ({
             owner = method_.target.owner;
             method_name = method_.target.name;
             input = Option.map lower_ty input;
             default;
           }
            : Generator.t),
        lower_ty output )
  | ret -> (None, lower_ty ret)

let lower_method ~debug layout (method_ : T.Method.t) =
  match method_.body with
  | Intrinsic _ -> Ok None
  | Source body ->
      let name = Symbols.method_ method_.target in
      let generator, ret = generator_spec method_ in
      let builder =
        create
          ?entry_label:
            (Option.map (fun _ -> Loir_generators.body_label) generator)
          layout ~name
      in
      let%bind builder = Runtime.Initialize.locals builder method_.locals in
      let%bind builder = Lower_stmt.block ~debug builder None body in
      let%bind builder =
        if not (is_open builder) then Ok builder
        else if ret = TVoid || Option.is_some generator then
          (* Running off the end of a generator body is completion. *)
          terminate builder (Ret None)
        else Error Lower_error.Non_void_fall_through
      in
      let%bind func =
        finish builder
          ~params:(("this", TPtr) :: lower_vars method_.formals)
          ~locals:(lower_vars method_.locals)
          ~ret
          ~source:
            (Some
               (source ~name:method_.target.name ~owner:method_.target.owner
                  ~loc:method_.loc ~ret:method_.target.ret method_.formals
                  method_.locals))
          ~generator
      in
      Ok (Some func)

(* A synthesized constructor is compiler-made code: under -g it has no lines
   and no source variables, so a debugger has nothing to stop in. *)
let lower_constructor ~debug layout (constructor : T.Constructor.t) =
  let debug = debug && not constructor.synthesized in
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
    ~ret:TVoid
    ~source:
      (if constructor.synthesized then None
       else
         Some
           (source ~name:constructor.target.owner
              ~owner:constructor.target.owner ~loc:constructor.loc
              ~ret:Liveoak_frontend.Ty.Void constructor.formals
              constructor.locals))
    ~generator:None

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
  finish builder ~params:[] ~locals:[] ~ret:TInt ~source:None ~generator:None

let lower_class layout (c : T.Class.t) : Class.t =
  {
    name = c.name;
    parent = c.parent;
    fields =
      List.map
        (fun (f : T.Field.t) ->
          {
            Field.owner = f.owner;
            name = f.name;
            ty = lower_ty f.ty;
            source = source_ty f.ty;
          })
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
