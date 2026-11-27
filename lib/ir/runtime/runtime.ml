open Liveoak_frontend
open Loir
open Loir_builder
open Core.Result.Let_syntax
module T = Dast
module Global = Liveoak_sema.Global

let class_descriptor name = Operand.Global ("lo.class." ^ name)
let empty_string = Operand.Global "LO_EMPTY_STRING"
let abort_generator_exhausted = "lo_abort_generator_exhausted"
let abort_generator_running = "lo_abort_generator_running"
let abort_generator_unstarted = "lo_abort_generator_unstarted"

let preamble_object : Global.t -> Operand.t = function
  | In -> Global "lo.preamble.in"
  | Out -> Global "lo.preamble.out"
  | Err -> Global "lo.preamble.err"

let call builder ty callee args =
  let builder, dest = fresh_temp builder ty in
  let%bind builder =
    emit builder (Instr.Call { dest = Some dest; callee; args })
  in
  Ok (builder, Operand.Temp dest)

let primitive_call builder (primitive : T.Expr.prim) operands =
  match (primitive, operands) with
  | String_concat, [ _; _ ] -> call builder TPtr "lo_string_concat" operands
  | String_repeat, [ _; _ ] -> call builder TPtr "lo_string_repeat" operands
  | String_compare, [ _; _ ] -> call builder TInt "lo_string_compare" operands
  | String_reverse, [ _ ] -> call builder TPtr "lo_string_reverse" operands
  | Cast_check target, [ operand ] ->
      call builder TPtr "lo_cast_check" [ operand; class_descriptor target ]
  | Instance_of target, [ operand ] ->
      call builder TBool "lo_instanceof" [ operand; class_descriptor target ]
  | _ -> Error Lower_error.Prim_arity

(** Uninitialized data. LiveOak's defaults are a language rule, not something
    the runtime dictates, but every one of them is either the zero fill
    [lo_alloc] gives or a pointer to the runtime's empty string — so they live
    here, beside the two things they are built out of. *)
module Initialize = struct
  (* Zero bits already read as 0, false and null, so those need no store of their
     own; only a String has to be pointed at the runtime's empty string. *)
  let default_value : Ty.t -> Operand.t option = function
    | Ty.Int -> Some (Int 0l)
    | Ty.Bool -> Some (Bool false)
    | Ty.String -> Some empty_string
    | Ty.Class _ | Ty.Null | Ty.Gen _ -> Some Null
    | Ty.Void -> None

  let zero_filled : Ty.t -> bool = function
    | Ty.Int | Ty.Bool | Ty.Class _ | Ty.Null | Ty.Gen _ -> true
    | Ty.String | Ty.Void -> false

  let allocate builder class_name =
    let%bind builder, object_ =
      call builder TPtr "lo_alloc" [ class_descriptor class_name ]
    in
    let%bind builder =
      Core.List.fold_result
        (Layout.fields (layout builder) class_name)
        ~init:builder
        ~f:(fun builder (field : T.Field.t) ->
          if zero_filled field.ty then Ok builder
          else
            match default_value field.ty with
            | Some value ->
                emit builder
                  (Instr.Store
                     {
                       base = object_;
                       offset = Offset.Field field.index;
                       value;
                     })
            | None -> Error Lower_error.Void_variable)
    in
    Ok (builder, object_)

  let locals builder locals =
    Core.List.fold_result locals ~init:builder ~f:(fun builder (v : T.Var.t) ->
        match default_value v.ty with
        | Some value -> emit builder (Instr.Copy { dest = v.name; src = value })
        | None -> Error Lower_error.Void_variable)
end
