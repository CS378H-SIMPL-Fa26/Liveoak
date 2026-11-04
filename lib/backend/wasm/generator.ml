(* Split structured generator bodies at control-flow edges and suspension
   points. The emitter dispatches these states without preserving a WASM stack. *)
module D = Liveoak_ir.Dast
module Ty = Liveoak_frontend.Ty

type step =
  | Eval of D.Stmt.t * int
  | Jump of int
  | Test of D.Expr.t * int * int
  | Suspend of D.Expr.t * int
  | Accept of D.Target.t * int
  | Finish

type t = {
  method_ : D.Method.t;
  input : Ty.t;
  output : Ty.t;
  entry : int;
  states : (int * step) list;
}

(* The first two fields are scalars. Every reference that survives a yield
   lives in a descriptor-traced field, including the original receiver. *)
let state_index = 0
let resume_index = 1
let receiver_index = 2
let variable_index (v : D.Var.t) = 3 + v.slot

let class_name (m : D.Method.t) =
  "__gen." ^ m.target.owner ^ "." ^ m.target.name

let resume_target t : D.Method_ref.t =
  {
    owner = class_name t.method_;
    name = "resume";
    params = [ t.input ];
    ret = t.output;
  }

let create (m : D.Method.t) =
  let input, output =
    match m.target.ret with
    | Ty.Gen { input; output } -> (Option.value input ~default:Ty.Int, output)
    | _ -> invalid_arg "Generator.create: ordinary method"
  in
  let states = ref [] and next_id = ref 0 in
  let fresh () =
    incr next_id;
    !next_id
  in
  let define id step = states := (id, step) :: !states in
  let add step =
    let id = fresh () in
    define id step;
    id
  in
  let rec block body next exit =
    List.fold_right
      (fun s next -> stmt s next exit)
      (Liveoak_support.Nonempty.to_list body)
      next
  and stmt (s : D.Stmt.t) next exit =
    match s.desc with
    | Assign _ | CallStmt _ -> add (Eval (s, next))
    | Skip -> next
    | Yield value -> add (Suspend (value, next))
    | Receive (target, value) ->
        add (Suspend (value, add (Accept (target, next))))
    | If (condition, yes, no) ->
        let yes = block yes next exit in
        let no = block no next exit in
        add (Test (condition, yes, no))
    | While (condition, body) ->
        let head = fresh () in
        let body = block body head (Some next) in
        define head (Test (condition, body, next));
        head
    | Break -> (
        match exit with
        | Some target -> add (Jump target)
        | None -> invalid_arg "Generator.create: break outside loop")
    | Return _ -> invalid_arg "Generator.create: return in generator"
  in
  let finish = add Finish in
  let entry =
    match m.body with
    | Source body -> block body finish None
    | Intrinsic _ -> invalid_arg "Generator.create: intrinsic generator"
  in
  {
    method_ = m;
    input;
    output;
    entry;
    states = List.sort (fun (a, _) (b, _) -> Int.compare a b) !states;
  }
