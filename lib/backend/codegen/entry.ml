open Wasm
module Layout = Liveoak_ir.Layout

(* The runtime is initialized before the frame is registered (ABI §3.6);
   the frame's one root is the Main object. Shutdown is native-only. *)
let emit layout literals : Func.t =
  let frame =
    Frame.create ~receiver:false layout literals ~formals:[] ~locals:[]
  in
  let constructor, main = Layout.entry layout in
  Frame.define frame ~symbol:"lo_entry"
    ~prelude:[ Instr.Call "lo_runtime_init" ]
    { params = 0; results = 1 }
    (Construct.emit ~expr:Expr.emit frame constructor []
    @ [ Instr.Call (Abi_constants.method_symbol ~owner:main.owner main.name) ]
    @ Stmt.return_ frame)
