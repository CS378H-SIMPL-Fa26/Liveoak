open Liveoak_frontend
open Loir
open Loir_builder
open Core.Result.Let_syntax
module T = Liveoak_sema.Typed_ast
module Global = Liveoak_sema.Global

let class_descriptor name = Operand.Global ("lo.class." ^ name)
let empty_string = Operand.Global "LO_EMPTY_STRING"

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

let alloc builder class_name =
  call builder TPtr "lo_alloc" [ class_descriptor class_name ]

let cast_check builder operand ~target =
  call builder TPtr "lo_cast_check" [ operand; class_descriptor target ]

let instance_of builder operand ~target =
  call builder TBool "lo_instanceof" [ operand; class_descriptor target ]

let string_concat builder lhs rhs =
  call builder TPtr "lo_string_concat" [ lhs; rhs ]

let string_repeat builder lhs rhs =
  call builder TPtr "lo_string_repeat" [ lhs; rhs ]

let string_compare builder lhs rhs =
  call builder TInt "lo_string_compare" [ lhs; rhs ]

let string_reverse builder operand =
  call builder TPtr "lo_string_reverse" [ operand ]

(* [Output] methods take the stream as a trailing argument. *)
let stream : Global.t -> Operand.t list = function
  | In -> []
  | Out -> [ Int 0l ]
  | Err -> [ Int 1l ]

let routine : Global.t -> method_name -> symbol option = function
  | In -> (
      function
      | "read_int" -> Some "lo_read_int"
      | "read_bool" -> Some "lo_read_bool"
      | "read_string" -> Some "lo_read_string"
      | "eof" -> Some "lo_eof"
      | _ -> None)
  | Out | Err -> (
      function
      | "print_int" -> Some "lo_print_int"
      | "print_bool" -> Some "lo_print_bool"
      | "print_string" -> Some "lo_print_string"
      | "println" -> Some "lo_println"
      | _ -> None)

let preamble_call builder global ~name ~ret ~args =
  let%bind callee =
    match routine global name with
    | Some callee -> Ok callee
    | None -> Error Lower_error.Unknown_preamble_method
  in
  let builder, dest =
    if ret = TVoid then (builder, None)
    else
      let builder, temp = fresh_temp builder ret in
      (builder, Some temp)
  in
  let%bind builder =
    emit builder (Instr.Call { dest; callee; args = args @ stream global })
  in
  Ok (builder, Option.map (fun temp -> Operand.Temp temp) dest)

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
    | Ty.Class _ | Ty.Null -> Some Null
    | Ty.Void -> None

  let zero_filled : Ty.t -> bool = function
    | Ty.Int | Ty.Bool | Ty.Class _ | Ty.Null -> true
    | Ty.String | Ty.Void -> false

  let allocate builder class_name =
    let%bind builder, object_ = alloc builder class_name in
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
