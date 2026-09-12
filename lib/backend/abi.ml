(* The runtime ABI at the wasm pointer width, and the symbols the generated
   code and data are named by. *)

open Liveoak_frontend

(* The object header is class_descriptor, gc_bits, flags; fields follow it,
   one i32 each. *)
let header_size = 12
let field_offset index = header_size + (4 * index)

(* A ClassDescriptor is eight i32s: name, name_len, parent, instance_size,
   pointer_offsets, pointer_count, vtable_size, vtable. *)
let descriptor_size = 32
let descriptor_vtable_offset = 28

(* A StringObject is the header, the byte length, then the bytes. *)
let string_length_offset = 12
let string_data_offset = 16

(* A ShadowFrame is parent, num_roots, then the roots. Frames are carved from
   the linker's stack, which stays 16-byte aligned. *)
let root_offset index = 8 + (4 * index)
let frame_size roots = (8 + (4 * roots) + 15) land lnot 15

(* The Output singletons carry one hidden field telling stdout from stderr. *)
let stream_offset = field_offset 0

(* Strings and objects are references into linear memory: collector roots. *)
let is_pointer : Ast.ty -> bool = function
  | TString | TClass _ -> true
  | TInt | TBool | TVoid -> false

let method_symbol ~owner name = Printf.sprintf "lo.user.%s.%s" owner name
let constructor_symbol ~owner arity = Printf.sprintf "lo.ctor.%s.%d" owner arity
let class_symbol name = "lo.class." ^ name
let vtable_symbol name = "lo.vtable." ^ name
let pointers_symbol name = "lo.ptrs." ^ name
let name_symbol name = "lo.name." ^ name

let global_symbol : Liveoak_sema.Typed_ast.Binding.global -> string = function
  | In -> "lo.preamble.in"
  | Out -> "lo.preamble.out"
  | Err -> "lo.preamble.err"

(* Every function takes `this` first; [results] is 1 unless it returns void. *)
let signature_of (target : Liveoak_sema.Typed_ast.Method_ref.t) =
  (1 + List.length target.params, if target.ret = TVoid then 0 else 1)
