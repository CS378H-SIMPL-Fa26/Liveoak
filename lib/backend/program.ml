open Liveoak_wasm

let assemble (Liveoak_sema.Typed_ast.Program classes) : Assembly.t =
  let table = Classes.of_program classes and literals = Literals.create () in
  (* Functions come before literal data: emitting them fills the pool. *)
  let functions =
    List.concat_map (Class.functions table literals) classes
    @ [ Entry.emit table ]
  in
  {
    declarations =
      Runtime.declarations @ Preamble.declarations @ Entry.declarations
      @ List.concat_map Class.declarations classes;
    functions = Runtime.helpers @ Preamble.helpers @ functions;
    data =
      List.concat_map Class.data classes
      @ Preamble.data @ Literals.data literals;
  }

let to_string program = Assembly.to_string (assemble program)
let write channel program = output_string channel (to_string program)
