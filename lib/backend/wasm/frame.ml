open Liveoak_sema
open Assembly
module Ty = Liveoak_frontend.Ty

let local_get n = "local.get " ^ Int.to_string n
let i32 n = "i32.const " ^ Int.to_string n

(* -------------------------------------------------------------------- *)
(* The frame                                                            *)

(* A function, as its frame needs to know it: its name and type, its
   variables. Every index below is derived from these and the temporaries
   claimed during emission.

   Wasm locals, in order:   this?  formals  locals  fp  result  scalar temporaries
   Frame roots, in order:   this?  variables (by slot)   pointer temporaries

   A variable's root and wasm local are both [this + slot]; a pointer uses
   the root, a scalar the local, and the other index stays unused. *)
type t = {
  symbol : string;
  signature : Signature.t;
  formals : Typed_ast.Var.t list;
  locals : Typed_ast.Var.t list;
}

type claimed = { slots : int; locals : int }
(** temporaries claimed so far, by kind *)

let none_claimed = { slots = 0; locals = 0 }
let has_receiver frame = frame.signature.params > List.length frame.formals
let this frame = if has_receiver frame then 1 else 0
let variables frame = List.length frame.formals + List.length frame.locals
let fp frame = this frame + variables frame
let result_local frame = fp frame + 1

let of_method (m : Typed_ast.Method.t) =
  {
    symbol = Abi_constants.method_symbol ~owner:m.target.owner m.target.name;
    signature = Abi_constants.signature_of m.target;
    formals = m.formals;
    locals = m.locals;
  }

let of_constructor (c : Typed_ast.Constructor.t) =
  {
    symbol =
      Abi_constants.constructor_symbol ~owner:c.target.owner
        (List.length c.formals);
    signature = { params = 1 + List.length c.formals; results = 0 };
    formals = c.formals;
    locals = c.locals;
  }

let of_entry () =
  {
    symbol = "lo.start";
    signature = { params = 0; results = 1 };
    formals = [];
    locals = [];
  }

(* -------------------------------------------------------------------- *)
(* Places                                                               *)

type place = Slot of int | Local of int

let place frame (v : Typed_ast.Var.t) =
  if Abi_constants.is_pointer v.ty then Slot (this frame + v.slot)
  else Local (this frame + v.slot)

let self _ = Slot 0
let result frame = Local (result_local frame)

let temporary frame (claimed : claimed) ty =
  if Abi_constants.is_pointer ty then
    ( Slot (this frame + variables frame + claimed.slots),
      { claimed with slots = claimed.slots + 1 } )
  else
    ( Local (result_local frame + 1 + claimed.locals),
      { claimed with locals = claimed.locals + 1 } )

let read frame = function
  | Slot slot ->
      [
        local_get (fp frame);
        "i32.load " ^ Int.to_string (Abi_constants.root_offset slot);
      ]
  | Local local -> [ local_get local ]

let write frame place value =
  match place with
  | Slot slot ->
      (local_get (fp frame) :: value)
      @ [ "i32.store " ^ Int.to_string (Abi_constants.root_offset slot) ]
  | Local local -> value @ [ "local.set " ^ Int.to_string local ]

(* -------------------------------------------------------------------- *)
(* The function                                                         *)

(* What each root holds when the frame is registered: the collector reads
   every root, so each must be null or an object. The receiver and pointer
   formals come from their parameters; a String local starts as the empty
   string; everything else — class-typed locals, scalars' unused roots,
   temporaries — as null. *)
let initial_roots frame (claimed : claimed) =
  let variable (v : Typed_ast.Var.t) =
    if not (Abi_constants.is_pointer v.ty) then i32 0
    else if v.slot < List.length frame.formals then
      local_get (this frame + v.slot)
    else if Ty.equal v.ty String then "i32.const " ^ Abi_constants.empty_string
    else i32 0
  in
  let by_slot =
    List.sort (fun (a : Typed_ast.Var.t) b -> compare a.slot b.slot)
  in
  (if has_receiver frame then [ local_get 0 ] else [])
  @ List.map variable (by_slot (frame.formals @ frame.locals))
  @ List.init claimed.slots (fun _ -> i32 0)

(* Returns leave their value in the result local and branch out of the
   body's block; it is pushed after the frame is released. (A branch never
   carries a value: LLVM 14, the grading image's, rejects that.) *)
let define frame (claimed : claimed) body : Func.t =
  let fp = fp frame in
  let roots = initial_roots frame claimed in
  let size = Abi_constants.frame_size (List.length roots) in
  let init slot value =
    [
      local_get fp;
      value;
      "i32.store " ^ Int.to_string (Abi_constants.root_offset slot);
    ]
  in
  let prologue =
    [
      "global.get " ^ Abi_constants.stack_pointer;
      i32 size;
      "i32.sub";
      "local.tee " ^ Int.to_string fp;
      "global.set " ^ Abi_constants.stack_pointer;
      local_get fp;
      i32 (List.length roots);
      "i32.store 4";
    ]
    @ List.concat (List.mapi init roots)
    @ [ local_get fp; "call lo_push_frame" ]
  in
  let epilogue =
    [
      "call lo_pop_frame";
      local_get fp;
      i32 size;
      "i32.add";
      "global.set " ^ Abi_constants.stack_pointer;
    ]
  in
  let fallthrough, result =
    if frame.signature.results = 0 then ([], [])
    else ([ "unreachable" ], [ local_get (result_local frame) ])
  in
  {
    symbol = frame.symbol;
    signature = frame.signature;
    locals = List.length frame.locals + 2 + claimed.locals;
    body = prologue @ Body.block (body @ fallthrough) @ epilogue @ result;
  }
