open Wasm
module T = Liveoak_sema.Typed_ast
module Layout = Liveoak_ir.Layout

type t = {
  layout : Layout.t;
  literals : Literals.t;
  this : int;  (** 1 if the function takes a receiver, else 0 *)
  locals : int;
  roots : (int * int) list;  (** frame slot of a pointer variable -> root *)
  initial : Instr.t list;  (** what each fixed root starts as, in order *)
  fp : int;
  result : int;  (** the wasm local a return leaves its value in *)
  mutable temp_roots : int;
  mutable max_temp_roots : int;
  mutable temp_scalars : int;
  mutable max_temp_scalars : int;
}

(* Roots: the receiver, then every pointer formal and local. A formal's root
   starts as its parameter, a local's as its type's default: the empty string
   for a String, null for a class. *)
let create ?(receiver = true) layout literals ~(formals : T.Var.t list)
    ~(locals : T.Var.t list) =
  let this = if receiver then 1 else 0 in
  let pointers =
    List.filter (fun (v : T.Var.t) -> Abi_constants.is_pointer v.ty)
  in
  let vars = pointers formals @ pointers locals in
  let initial (v : T.Var.t) =
    if v.slot < List.length formals then Instr.Local_get (this + v.slot)
    else if v.ty = Liveoak_frontend.Ast.TString then
      Instr.Address Abi_constants.empty_string
    else Instr.int 0
  in
  {
    layout;
    literals;
    this;
    locals = List.length locals;
    roots = List.mapi (fun i (v : T.Var.t) -> (v.slot, this + i)) vars;
    initial =
      (if receiver then [ Instr.Local_get 0 ] else []) @ List.map initial vars;
    fp = this + List.length formals + List.length locals;
    result = this + List.length formals + List.length locals + 1;
    temp_roots = 0;
    max_temp_roots = 0;
    temp_scalars = 0;
    max_temp_scalars = 0;
  }

let layout frame = frame.layout
let literals frame = frame.literals
let set_result frame = [ Instr.Local_set frame.result ]

let load_root frame root =
  [ Instr.Local_get frame.fp; Load (Abi_constants.root_offset root) ]

let this frame = load_root frame 0

let root_of frame (v : T.Var.t) =
  match List.assoc_opt v.slot frame.roots with
  | Some root -> root
  | None -> invalid_arg ("Frame.root_of: " ^ v.name)

(* A scalar's wasm local is its slot, after the receiver. *)
let read frame (v : T.Var.t) =
  if Abi_constants.is_pointer v.ty then load_root frame (root_of frame v)
  else [ Instr.Local_get (frame.this + v.slot) ]

let write frame (v : T.Var.t) value =
  if Abi_constants.is_pointer v.ty then
    (Instr.Local_get frame.fp :: value)
    @ [ Instr.Store (Abi_constants.root_offset (root_of frame v)) ]
  else value @ [ Instr.Local_set (frame.this + v.slot) ]

type held = Root of int | Scalar of int

let hold frame ~pointer =
  if pointer then (
    let root = List.length frame.initial + frame.temp_roots in
    frame.temp_roots <- frame.temp_roots + 1;
    frame.max_temp_roots <- max frame.max_temp_roots frame.temp_roots;
    Root root)
  else
    let local = frame.result + 1 + frame.temp_scalars in
    frame.temp_scalars <- frame.temp_scalars + 1;
    frame.max_temp_scalars <- max frame.max_temp_scalars frame.temp_scalars;
    Scalar local

let park frame held value =
  match held with
  | Root root ->
      (Instr.Local_get frame.fp :: value)
      @ [ Instr.Store (Abi_constants.root_offset root) ]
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

(* Fixed roots start as recorded; temporaries start null. The frame is
   registered on entry and released after the body's block, which every
   return branches to after leaving its value in the result local; the value
   is pushed once the frame is gone. A branch never carries a value: LLVM 14's
   assembler, the grading image's, does not account for one. *)
let define ?(prelude = []) frame ~symbol (signature : Signature.t) body : Func.t
    =
  let initial =
    frame.initial @ List.init frame.max_temp_roots (fun _ -> Instr.int 0)
  in
  let roots = List.length initial in
  let size = Abi_constants.frame_size roots in
  let init root value =
    [ Instr.Local_get frame.fp; value; Store (Abi_constants.root_offset root) ]
  in
  let prologue =
    [
      Instr.Global_get Abi_constants.stack_pointer;
      Instr.int size;
      Sub;
      Local_tee frame.fp;
      Global_set Abi_constants.stack_pointer;
    ]
    @ [ Instr.Local_get frame.fp; Instr.int roots; Store 4 ]
    @ List.concat (List.mapi init initial)
    @ [ Instr.Local_get frame.fp; Call "lo_push_frame" ]
  in
  let epilogue =
    [
      Instr.Call "lo_pop_frame";
      Local_get frame.fp;
      Instr.int size;
      Add;
      Global_set Abi_constants.stack_pointer;
    ]
  in
  let fallthrough, result =
    if signature.results = 0 then ([], [])
    else ([ Instr.Unreachable ], [ Instr.Local_get frame.result ])
  in
  {
    symbol;
    signature;
    locals = frame.locals + 2 + frame.max_temp_scalars;
    body =
      prelude @ prologue
      @ [ Instr.Block (Unit, body @ fallthrough) ]
      @ epilogue @ result;
  }
