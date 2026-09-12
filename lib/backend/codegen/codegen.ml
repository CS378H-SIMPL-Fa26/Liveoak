open Wasm

let emit (Liveoak_sema.Typed_ast.Program classes) : Assembly.t =
  let table = Classes.of_program classes and literals = Literals.create () in
  (* Functions come before literal data: emitting them fills the pool. *)
  let functions =
    Runtime.helpers @ Preamble.helpers
    @ List.concat_map (Class.functions table literals) classes
    @ [ Entry.emit table literals ]
  in
  let declare (f : Func.t) = Decl.Functype (f.symbol, f.signature) in
  {
    declarations = Runtime.declarations @ List.map declare functions;
    functions;
    data =
      List.concat_map (Class.data table) classes
      @ Preamble.data @ Literals.data literals;
  }
