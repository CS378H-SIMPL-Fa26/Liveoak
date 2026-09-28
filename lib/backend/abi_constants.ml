(* The runtime ABI at the wasm pointer width: object and frame layout, the
   symbols the object names things by, and which LO types are collector
   roots. *)

open Liveoak_frontend
open Liveoak_sema
module Layout = Liveoak_ir.Layout

let header_size = 12
let field_offset index = header_size + (4 * index)
let descriptor_size = 32
let descriptor_vtable_offset = 28
let string_length_offset = 12
let string_data_offset = 16
(* A ShadowFrame is parent, num_roots, then the roots; 16-byte aligned. *)
let root_offset index = 8 + (4 * index)
let frame_size roots = (8 + (4 * roots) + 15) land lnot 15
let stream_offset = field_offset 0

let is_pointer : Ty.t -> bool = function
  | Ty.String | Ty.Class _ | Ty.Null -> true
  | Ty.Int | Ty.Bool | Ty.Void -> false

(* Header plus the effective fields; Output carries one hidden field, its
   stream. *)
let instance_size layout name =
  header_size
  + (4 * List.length (Layout.fields layout name))
  + if name = "Output" then 4 else 0

(* Byte offsets of every effective pointer field, for the class descriptor. *)
let pointer_offsets layout name =
  List.filter_map
    (fun (f : Typed_ast.Field.t) ->
      if is_pointer f.ty then Some (field_offset f.index) else None)
    (Layout.fields layout name)

(* The effective String fields, which a new object must set to the empty
   string after lo_alloc zero-fills it. *)
let string_fields layout name =
  List.filter
    (fun (f : Typed_ast.Field.t) -> Ty.equal f.ty String)
    (Layout.fields layout name)

let signature_of (target : Typed_ast.Method_ref.t) : Wasm.Signature.t =
  {
    params = 1 + List.length target.params;
    results = (if Ty.equal target.ret Void then 0 else 1);
  }

let method_symbol ~owner name = Printf.sprintf "lo.user.%s.%s" owner name
let constructor_symbol ~owner arity = Printf.sprintf "lo.ctor.%s.%d" owner arity
let class_symbol name = "lo.class." ^ name
let vtable_symbol name = "lo.vtable." ^ name
let pointers_symbol name = "lo.ptrs." ^ name
let name_symbol name = "lo.name." ^ name

let global_symbol : Typed_ast.Binding.global -> string = function
  | In -> "lo.preamble.in"
  | Out -> "lo.preamble.out"
  | Err -> "lo.preamble.err"

(* A literal's symbol is a function of its bytes, so code can name one
   without a table; the hex is exact, distinct bytes giving distinct
   symbols. *)
let literal_symbol bytes =
  ".L.str."
  ^ String.concat ""
      (List.map
         (fun c -> Printf.sprintf "%02x" (Char.code c))
         (List.of_seq (String.to_seq bytes)))

let empty_string = "LO_EMPTY_STRING"
let stack_pointer = "__stack_pointer"
