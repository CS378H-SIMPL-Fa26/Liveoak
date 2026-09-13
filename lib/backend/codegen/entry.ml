open Wasm

(* The runtime is initialized before the frame is registered (ABI §3.6);
   the frame's one root is the Main object. Shutdown is native-only. *)
let emit classes literals : Func.t =
  let frame =
    Frame.create ~receiver:false classes literals ~formals:[] ~locals:[]
  in
  let main =
    Construct.emit ~expr:Expr.emit frame { owner = "Main"; params = [] } []
  in
  Frame.define frame ~symbol:"lo_entry"
    ~prelude:[ Instr.Call "lo_runtime_init" ]
    { params = 0; results = 1 }
    (main
    @ [ Instr.Call (Abi_constants.method_symbol ~owner:"Main" "main") ]
    @ Stmt.return_ frame)
