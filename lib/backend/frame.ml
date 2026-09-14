open Liveoak_sema
open Wasm

(* A ShadowFrame is parent, num_roots, then the roots. Frames are carved from
   the linker's stack, which stays 16-byte aligned. *)
let root_offset index = 8 + (4 * index)
let frame_size roots = (8 + (4 * roots) + 15) land lnot 15
let local_get n = "local.get " ^ Int.to_string n
let i32 n = "i32.const " ^ Int.to_string n

(* -------------------------------------------------------------------- *)
(* The rule for the operand stack                                       *)

let rec may_collect (e : Typed_ast.Expr.t) =
  match e.desc with
  | Lit (LString _) | New _ | MethodCall _ -> true
  | Unary (Srev, _) | Binary ((Sconcat | Srepeat | Slt | Sgt | Seq), _, _) ->
      true
  | Lit (LInt _ | LBool _) | Var _ | This | Null -> false
  | Unary ((Ineg | Not), x) -> may_collect x
  | Binary (_, l, r) -> may_collect l || may_collect r
  | Cond (c, a, b) -> may_collect c || may_collect a || may_collect b
  | Cast (Upcast, operand) -> may_collect operand
  | Cast (Downcast, _) | InstanceOf _ -> true

let pointer (e : Typed_ast.Expr.t) = Abi_constants.is_pointer e.ty

let staged ?(receiver = false) operands =
  let rec exposed = function
    | [] -> false
    | e :: rest -> (pointer e && List.exists may_collect rest) || exposed rest
  in
  (receiver && List.exists may_collect operands) || exposed operands

(* -------------------------------------------------------------------- *)
(* Counting a body's temporaries                                        *)

(* (slots, locals) the emitter claims for a node and everything under it,
   mirroring Emit exactly: a staged list parks each operand by its kind; new
   parks its actuals and the object; a call its receiver; a field store its
   value in a local. *)
type count = { slots : int; locals : int }

let none = { slots = 0; locals = 0 }
let ( ++ ) a b = { slots = a.slots + b.slots; locals = a.locals + b.locals }
let sum counts = List.fold_left ( ++ ) none counts

let parked ?receiver operands =
  if not (staged ?receiver operands) then none
  else
    sum
      (List.map
         (fun e ->
           if pointer e then { slots = 1; locals = 0 }
           else { slots = 0; locals = 1 })
         operands)

let rec of_expr (e : Typed_ast.Expr.t) =
  match e.desc with
  | Lit _ | Var _ | This | Null -> none
  | New (_, actuals) ->
      (* always staged: the allocation comes between the actuals and the
         constructor *)
      { slots = 1; locals = 0 }
      ++ sum
           (List.map
              (fun a ->
                if pointer a then { slots = 1; locals = 0 }
                else { slots = 0; locals = 1 })
              actuals)
      ++ sum (List.map of_expr actuals)
  | MethodCall { receiver; actuals; _ } ->
      { slots = 1; locals = 0 }
      ++ parked ~receiver:true actuals
      ++ of_expr receiver
      ++ sum (List.map of_expr actuals)
  | Unary (_, x) | Cast (_, x) | InstanceOf (x, _) -> of_expr x
  | Binary ((And | Or), l, r) -> of_expr l ++ of_expr r
  | Binary (_, l, r) -> parked [ l; r ] ++ of_expr l ++ of_expr r
  | Cond (c, a, b) -> of_expr c ++ of_expr a ++ of_expr b

let rec of_stmt (s : Typed_ast.Stmt.t) =
  match s.desc with
  | Assign (Local _, e) -> of_expr e
  | Assign (Field _, e) -> { slots = 0; locals = 1 } ++ of_expr e
  | CallStmt { receiver; actuals; _ } ->
      { slots = 1; locals = 0 }
      ++ parked ~receiver:true actuals
      ++ of_expr receiver
      ++ sum (List.map of_expr actuals)
  | If (c, yes, no) -> of_expr c ++ of_block yes ++ of_block no
  | While (c, body) -> of_expr c ++ of_block body
  | Return e -> of_expr e
  | Break | Skip -> none

and of_block b = sum (List.map of_stmt (Liveoak_support.Nonempty.to_list b))

(* -------------------------------------------------------------------- *)
(* The layout                                                           *)

type t = {
  this : int;  (** 1 if the function takes a receiver, else 0 *)
  initial : Body.t;  (** what each variable's root starts as, in order *)
  locals : int;  (** the hoisted locals *)
  fp : int;
  result : int;
  temporaries : count;
  mutable next_slot : int;  (** temporaries claimed so far, by kind *)
  mutable next_local : int;
}

(* Root [this + slot] and wasm local [this + slot] both belong to the
   variable with that typed-tree slot; a pointer uses the root, a scalar the
   local, and the other stays unused. Root 0 is the receiver. A pointer
   formal's root starts as its parameter, a pointer local's as its type's
   default: the empty string for a String, null for a class. *)
let create ~receiver ~(formals : Typed_ast.Var.t list)
    ~(locals : Typed_ast.Var.t list) temporaries =
  let this = if receiver then 1 else 0 in
  let initial (v : Typed_ast.Var.t) =
    if not (Abi_constants.is_pointer v.ty) then i32 0
    else if v.slot < List.length formals then local_get (this + v.slot)
    else if v.ty = Liveoak_frontend.Ast.TString then
      "i32.const " ^ Abi_constants.empty_string
    else i32 0
  in
  let variables =
    List.sort
      (fun (a : Typed_ast.Var.t) b -> compare a.slot b.slot)
      (formals @ locals)
  in
  let fp = this + List.length variables in
  {
    this;
    initial =
      (if receiver then [ local_get 0 ] else []) @ List.map initial variables;
    locals = List.length locals;
    fp;
    result = fp + 1;
    temporaries;
    next_slot = 0;
    next_local = 0;
  }

let of_method (m : Typed_ast.Method.t) =
  create ~receiver:true ~formals:m.formals ~locals:m.locals
    (match m.body with Source b -> of_block b | Intrinsic _ -> none)

let of_constructor (c : Typed_ast.Constructor.t) =
  let delegation (d : Typed_ast.Constructor.delegation) =
    { slots = 1; locals = 0 }
    ++ parked ~receiver:true d.actuals
    ++ sum (List.map of_expr d.actuals)
  in
  create ~receiver:true ~formals:c.formals ~locals:c.locals
    (Option.fold ~none ~some:delegation c.delegate
    ++ sum (List.map of_stmt c.body))

let of_entry (constructor : Typed_ast.Constructor_ref.t) =
  create ~receiver:false ~formals:[] ~locals:[]
    (of_expr
       {
         desc = New (constructor, []);
         ty = TClass constructor.owner;
         loc = Liveoak_support.Loc.dummy;
       })

(* -------------------------------------------------------------------- *)
(* Places                                                               *)

type place = Slot of int | Local of int

let place frame (v : Typed_ast.Var.t) =
  if Abi_constants.is_pointer v.ty then Slot (frame.this + v.slot)
  else Local (frame.this + v.slot)

let self _ = Slot 0
let result frame = Local frame.result

let temporary frame ~pointer =
  if pointer then (
    if frame.next_slot >= frame.temporaries.slots then
      invalid_arg "Frame.temporary: more pointer temporaries than counted";
    frame.next_slot <- frame.next_slot + 1;
    Slot (List.length frame.initial + frame.next_slot - 1))
  else (
    if frame.next_local >= frame.temporaries.locals then
      invalid_arg "Frame.temporary: more scalar temporaries than counted";
    frame.next_local <- frame.next_local + 1;
    Local (frame.result + frame.next_local))

let read frame = function
  | Slot slot ->
      [ local_get frame.fp; "i32.load " ^ Int.to_string (root_offset slot) ]
  | Local local -> [ local_get local ]

let write frame place value =
  match place with
  | Slot slot ->
      (local_get frame.fp :: value)
      @ [ "i32.store " ^ Int.to_string (root_offset slot) ]
  | Local local -> value @ [ "local.set " ^ Int.to_string local ]

(* -------------------------------------------------------------------- *)
(* The function                                                         *)

(* Variables' roots start as recorded; temporaries start null. The frame is
   registered on entry and released after the body's block, which every
   return branches to after leaving its value in the result local; the value
   is pushed once the frame is gone. A branch never carries a value: LLVM 14's
   assembler, the grading image's, does not account for one. *)
let define frame ~symbol (signature : Signature.t) body : Func.t =
  let initial =
    frame.initial @ List.init frame.temporaries.slots (fun _ -> i32 0)
  in
  let roots = List.length initial in
  let size = frame_size roots in
  let init slot value =
    [
      local_get frame.fp; value; "i32.store " ^ Int.to_string (root_offset slot);
    ]
  in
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
    locals = frame.locals + 2 + frame.temporaries.locals;
    body = prologue @ Body.block (body @ fallthrough) @ epilogue @ result;
  }
