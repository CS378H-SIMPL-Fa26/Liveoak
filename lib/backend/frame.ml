open Liveoak_wasm
module T = Liveoak_sema.Typed_ast

type t = {
  classes : Classes.t;
  literals : Literals.t;
  roots : (int * int) list;  (** frame slot of a pointer variable -> root *)
  formals : int;
  locals : int;
  fixed_roots : int;  (** `this` and the pointer variables *)
  fp : int;
  mutable temp_roots : int;
  mutable max_temp_roots : int;
  mutable temp_scalars : int;
  mutable max_temp_scalars : int;
}

(* Roots: `this`, then every pointer formal and local. *)
let create classes literals ~(formals : T.Var.t list) ~(locals : T.Var.t list) =
  let pointers = List.filter (fun (v : T.Var.t) -> Abi.is_pointer v.ty) in
  let roots =
    List.mapi
      (fun i (v : T.Var.t) -> (v.slot, i + 1))
      (pointers formals @ pointers locals)
  in
  {
    classes;
    literals;
    roots;
    formals = List.length formals;
    locals = List.length locals;
    fixed_roots = 1 + List.length roots;
    fp = 1 + List.length formals + List.length locals;
    temp_roots = 0;
    max_temp_roots = 0;
    temp_scalars = 0;
    max_temp_scalars = 0;
  }

let classes frame = frame.classes
let literals frame = frame.literals

let load_root frame root =
  [ Instr.Local_get frame.fp; Load (Abi.root_offset root) ]

let this frame = load_root frame 0

let root_of frame (v : T.Var.t) =
  match List.assoc_opt v.slot frame.roots with
  | Some root -> root
  | None -> invalid_arg ("Frame.root_of: " ^ v.name)

(* A variable's parameter or local is one past its slot: `this` is first. *)
let read frame (v : T.Var.t) =
  if Abi.is_pointer v.ty then load_root frame (root_of frame v)
  else [ Instr.Local_get (v.slot + 1) ]

let write frame (v : T.Var.t) value =
  if Abi.is_pointer v.ty then
    (Instr.Local_get frame.fp :: value)
    @ [ Instr.Store (Abi.root_offset (root_of frame v)) ]
  else value @ [ Instr.Local_set (v.slot + 1) ]

type held = Root of int | Scalar of int

let hold frame ~pointer =
  if pointer then (
    let root = frame.fixed_roots + frame.temp_roots in
    frame.temp_roots <- frame.temp_roots + 1;
    frame.max_temp_roots <- max frame.max_temp_roots frame.temp_roots;
    Root root)
  else
    let local = frame.fp + 1 + frame.temp_scalars in
    frame.temp_scalars <- frame.temp_scalars + 1;
    frame.max_temp_scalars <- max frame.max_temp_scalars frame.temp_scalars;
    Scalar local

let park frame held value =
  match held with
  | Root root ->
      (Instr.Local_get frame.fp :: value)
      @ [ Instr.Store (Abi.root_offset root) ]
  | Scalar local -> value @ [ Instr.Local_set local ]

let unpark frame = function
  | Root root -> load_root frame root
  | Scalar local -> [ Instr.Local_get local ]

let with_temps frame emit =
  let roots = frame.temp_roots and scalars = frame.temp_scalars in
  let result = emit () in
  frame.temp_roots <- roots;
  frame.temp_scalars <- scalars;
  result

let define frame ~symbol (signature : Signature.t) body : Func.t =
  let roots = frame.fixed_roots + frame.max_temp_roots in
  let size = Abi.frame_size roots in
  let init root =
    let value =
      match List.find_opt (fun (_, r) -> r = root) frame.roots with
      | Some (slot, _) when slot < frame.formals -> Instr.Local_get (slot + 1)
      | Some _ -> Instr.int 0
      | None -> if root = 0 then Instr.Local_get 0 else Instr.int 0
    in
    [ Instr.Local_get frame.fp; value; Store (Abi.root_offset root) ]
  in
  let prologue =
    [
      Instr.Global_get Abi.stack_pointer;
      Instr.int size;
      Sub;
      Local_tee frame.fp;
      Global_set Abi.stack_pointer;
    ]
    @ [ Instr.Local_get frame.fp; Instr.int roots; Store 4 ]
    @ List.concat_map init (List.init roots Fun.id)
    @ [ Instr.Local_get frame.fp; Call "lo_push_frame" ]
  in
  let epilogue =
    [
      Instr.Call "lo_pop_frame";
      Local_get frame.fp;
      Instr.int size;
      Add;
      Global_set Abi.stack_pointer;
    ]
  in
  let result, fallthrough =
    if signature.results = 0 then (Instr.Unit, [])
    else (I32, [ Instr.Unreachable ])
  in
  {
    symbol;
    signature;
    locals = frame.locals + 1 + frame.max_temp_scalars;
    body = prologue @ [ Instr.Block (result, body @ fallthrough) ] @ epilogue;
  }
