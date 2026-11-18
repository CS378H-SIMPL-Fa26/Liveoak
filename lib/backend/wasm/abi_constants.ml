(* The runtime ABI at the wasm pointer width: object and frame layout, the
   symbols the object names things by. *)

let header_size = 12
let field_offset index = header_size + (4 * index)
let descriptor_vtable_offset = 28

(* A ShadowFrame is parent, num_roots, then the roots; 16-byte aligned. *)
let root_offset index = 8 + (4 * index)
let frame_size roots = (8 + (4 * roots) + 15) land lnot 15
let stream_offset = field_offset 0
let method_symbol ~owner name = Printf.sprintf "lo.user.%s.%s" owner name
let class_symbol name = "lo.class." ^ name
let vtable_symbol name = "lo.vtable." ^ name
let pointers_symbol name = "lo.ptrs." ^ name
let name_symbol name = "lo.name." ^ name
let global_symbol g = "lo.preamble." ^ Liveoak_sema.Global.name g

(* A literal's symbol is a function of its bytes, so code can name one
   without a table; the hex is exact, distinct bytes giving distinct
   symbols. *)
let literal_symbol bytes =
  ".L.str."
  ^ String.concat ""
      (List.map
         (fun c -> Printf.sprintf "%02x" (Char.code c))
         (List.of_seq (String.to_seq bytes)))

let stack_pointer = "__stack_pointer"
