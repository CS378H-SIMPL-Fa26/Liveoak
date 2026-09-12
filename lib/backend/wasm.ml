(* The program: every signature first, then the helpers, the functions, the
   entry point, and the data. Functions come before data because they fill
   the string pool the data section prints. *)

type t = Classes.t

let create (Liveoak_sema.Typed_ast.Program classes) = classes

let to_string (classes : t) =
  let strings = String_pool.create () in
  let functions =
    String.concat "" (List.map (Class.functions classes strings) classes)
    ^ Entry.emit classes
  in
  String.concat "\n"
    (Runtime.declarations @ Preamble.declarations @ Entry.declarations
    @ List.concat_map Class.signatures classes)
  ^ "\n" ^ Runtime.integer_helpers ^ Preamble.stderr_helpers ^ functions
  ^ String.concat "" (List.map Class.data classes)
  ^ Preamble.data ^ String_pool.data strings

let write channel wasm = output_string channel (to_string wasm)
