open Liveoak_sema
open Wasm
module Layout = Liveoak_ir.Layout

type place = Slot of int | Local of int

let local_get n = "local.get " ^ Int.to_string n
let i32 n = "i32.const " ^ Int.to_string n
let load slot = "i32.load " ^ Int.to_string (Abi_constants.root_offset slot)
let store slot = "i32.store " ^ Int.to_string (Abi_constants.root_offset slot)

type t = {
  layout : Layout.t;
  literals : Literals.t;
  this : int;  (** 1 if the function takes a receiver, else 0 *)
  initial : Body.t;  (** what each variable's root starts as *)
  locals : int;  (** the hoisted locals *)
  fp : int;
  result : int;
  mutable slots : int;  (** temporaries so far, by kind *)
  mutable temps : int;
}

(* Root [this + slot] and wasm local [this + slot] both belong to the
   variable with that typed-tree slot; a pointer uses the root, a scalar the
   local, and the other stays unused. Root 0 is the receiver. A pointer
   formal's root starts as its parameter, a pointer local's as its type's
   default: the empty string for a String, null for a class. *)
let create ?(receiver = true) layout literals ~(formals : Typed_ast.Var.t list)
    ~(locals : Typed_ast.Var.t list) =
  let this = if receiver then 1 else 0 in
  let initial (v : Typed_ast.Var.t) =
    if not (Abi_constants.is_pointer v.ty) then "i32.const 0"
    else if v.slot < List.length formals then local_get (this + v.slot)
    else if v.ty = Liveoak_frontend.Ast.TString then
      "i32.const " ^ Abi_constants.empty_string
    else "i32.const 0"
  in
  let variables =
    List.sort
      (fun (a : Typed_ast.Var.t) b -> compare a.slot b.slot)
      (formals @ locals)
  in
  let fp = this + List.length variables in
  {
    layout;
    literals;
    this;
    initial =
      (if receiver then [ local_get 0 ] else []) @ List.map initial variables;
    locals = List.length locals;
    fp;
    result = fp + 1;
    slots = 0;
    temps = 0;
  }

let layout frame = frame.layout
let literals frame = frame.literals

let place frame (v : Typed_ast.Var.t) =
  if Abi_constants.is_pointer v.ty then Slot (frame.this + v.slot)
  else Local (frame.this + v.slot)

let self _ = Slot 0
let result frame = Local frame.result

let temporary frame ~pointer =
  if pointer then (
    frame.slots <- frame.slots + 1;
    Slot (List.length frame.initial + frame.slots - 1))
  else (
    frame.temps <- frame.temps + 1;
    Local (frame.result + frame.temps))

let read frame = function
  | Slot slot -> [ local_get frame.fp; load slot ]
  | Local local -> [ local_get local ]

let write frame place value =
  match place with
  | Slot slot -> (local_get frame.fp :: value) @ [ store slot ]
  | Local local -> value @ [ "local.set " ^ Int.to_string local ]

(* Variables' slots start as recorded; temporaries start null. The frame is
   registered on entry and released after the body's block, which every
   return branches to after leaving its value in the result local; the value
   is pushed once the frame is gone. A branch never carries a value: LLVM 14's
   assembler, the grading image's, does not account for one. *)
let define frame ~symbol (signature : Signature.t) body : Func.t =
  let initial =
    frame.initial @ List.init frame.slots (fun _ -> "i32.const 0")
  in
  let roots = List.length initial in
  let size = Abi_constants.frame_size roots in
  let init slot value = [ local_get frame.fp; value; store slot ] in
  let prologue =
    [
      "global.get " ^ Abi_constants.stack_pointer;
      i32 size;
      "i32.sub";
      "local.tee " ^ Int.to_string frame.fp;
      "global.set " ^ Abi_constants.stack_pointer;
      local_get frame.fp;
      i32 roots;
      "i32.store 4";
    ]
    @ List.concat (List.mapi init initial)
    @ [ local_get frame.fp; "call lo_push_frame" ]
  in
  let epilogue =
    [
      "call lo_pop_frame";
      local_get frame.fp;
      i32 size;
      "i32.add";
      "global.set " ^ Abi_constants.stack_pointer;
    ]
  in
  let fallthrough, result =
    if signature.results = 0 then ([], [])
    else ([ "unreachable" ], [ local_get frame.result ])
  in
  {
    symbol;
    signature;
    locals = frame.locals + 2 + frame.temps;
    body = prologue @ Body.block (body @ fallthrough) @ epilogue @ result;
  }
