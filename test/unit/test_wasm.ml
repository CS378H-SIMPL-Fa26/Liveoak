open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Liveoak_backend

let contains haystack needle =
  let haystack_length = String.length haystack in
  let needle_length = String.length needle in
  let rec search offset =
    if offset + needle_length > haystack_length then false
    else if String.sub haystack offset needle_length = needle then true
    else search (offset + 1)
  in
  search 0

let int value : Typed_ast.expr =
  { desc = Lit (LInt value); ty = TInt; eloc = Loc.dummy }

let string value : Typed_ast.expr =
  { desc = Lit (LString value); ty = TString; eloc = Loc.dummy }

let binary operator left right ty : Typed_ast.expr =
  { desc = Binary (operator, left, right); ty; eloc = Loc.dummy }

let cond condition yes no : Typed_ast.expr =
  { desc = Cond (condition, yes, no); ty = yes.ty; eloc = Loc.dummy }

let return value : Typed_ast.stmt = { desc = Return value; sloc = Loc.dummy }

let program result : Typed_ast.t =
  Program
    [
      {
        ret = TInt;
        mname = "main";
        formals = [];
        locals = [];
        body = Nonempty.(return result :: []);
        mloc = Loc.dummy;
      };
    ]

let () =
  let object_file =
    Wasm.create (program (int 42l)) Symtab.empty |> Wasm.to_bytes
  in
  let contents = Bytes.to_string object_file in
  assert (String.starts_with ~prefix:"\x00asm\x01\x00\x00\x00" contents);
  assert (contains contents "linking");
  assert (contains contents "reloc.CODE");
  let literal = "LiveOak \240\159\140\179" in
  let comparison = binary Seq (string literal) (string literal) TBool in
  let object_file =
    Wasm.create (program (cond comparison (int 42l) (int 0l))) Symtab.empty
    |> Wasm.to_bytes
  in
  let contents = Bytes.to_string object_file in
  assert (contains contents literal);
  assert (contains contents ".rodata.liveoak");
  assert (contains contents "lo_string_new");
  print_endline "test_wasm: relocatable object emitted"
