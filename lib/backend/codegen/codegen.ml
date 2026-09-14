open Wasm

let emit (Liveoak_sema.Typed_ast.Program classes, layout) : Assembly.t =
  let literals = Literals.create () in
  (* Functions come before literal data: emitting them fills the pool. *)
  let functions =
    Runtime.helpers @ Preamble.helpers
    @ List.concat_map (Class.functions layout literals) classes
    @ [ Entry.emit layout literals ]
  in
  let declare (f : Func.t) = Decl.Functype (f.symbol, f.signature) in
  {
    declarations = Runtime.declarations @ List.map declare functions;
    functions;
    data =
      List.concat_map (Class.data layout) classes
      @ Preamble.data @ Literals.data literals;
  }
