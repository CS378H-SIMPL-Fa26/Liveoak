open Liveoak_support

let run (Typed_ast.Program methods as program : Typed_ast.t) : Typed_ast.t =
  (match
     List.find_opt (fun (m : Typed_ast.method_decl) -> m.mname = "main") methods
   with
  | None ->
      Diag.errorf ~code:Error_code.E_NO_MAIN_METHOD
        "program declares no entry point 'int main()'"
  | Some { formals = []; ret = TInt; _ } -> ()
  | Some m ->
      Diag.errorf ~code:Error_code.E_MAIN_METHOD_SIGNATURE ~loc:m.mloc
        "entry point 'main' must be declared 'int main()' with no formals");
  program

let pass : (Typed_ast.t, Typed_ast.t) Pass.t =
  Pass.make ~name:"entrypoint" ~sentinel:Error_code.E_ENTRY_POINT_OTHER
    ~pp:Typed_ast.dump ~pp_in:Typed_ast.dump run
