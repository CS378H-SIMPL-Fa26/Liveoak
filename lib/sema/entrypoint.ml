open Liveoak_support
open Liveoak_frontend
open Typed_ast

let run (Program classes as program : t) : t =
  let main =
    match List.find_opt (fun (c : Class.t) -> c.name = "Main") classes with
    | Some c -> c
    | None ->
        Diag.errorf ~code:Error_code.E_NO_MAIN_CLASS
          "program declares no class 'Main'"
  in
  (match
     List.find_opt (fun (m : Method.t) -> m.target.name = "main") main.methods
   with
  | None ->
      Diag.errorf ~code:Error_code.E_NO_MAIN_METHOD ~loc:main.loc
        "class 'Main' declares no entry method 'int main()'"
  | Some m when Ty.equal m.target.ret Int && m.target.params = [] -> ()
  | Some m ->
      Diag.errorf ~code:Error_code.E_MAIN_METHOD_SIGNATURE ~loc:m.loc
        "entry point 'Main.main' must be declared 'int main()' with no formals");
  if
    not
      (List.exists
         (fun (c : Constructor.t) -> c.target.params = [])
         main.constructors)
  then
    Diag.errorf ~code:Error_code.E_MAIN_NO_ZERO_ARG_CONSTRUCTOR ~loc:main.loc
      "class 'Main' requires a zero-argument constructor";
  program

let pass : (t, t) Pass.t =
  Pass.make ~name:"entrypoint" ~sentinel:Error_code.E_ENTRY_POINT_OTHER ~pp:dump
    ~pp_in:dump run
