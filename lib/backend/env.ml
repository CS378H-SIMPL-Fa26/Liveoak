(* One function under emission. Pointer-typed variables live only in the
   frame's root slots, where the collector can see and update them; scalars
   and the frame address live in wasm locals. Wasm local numbering: `this`
   and the formals are the parameters, then the hoisted locals, then [fp],
   then the scalar temporaries. Temporaries are claimed while an operand
   list is evaluated and released once it is pushed. *)

module T = Liveoak_sema.Typed_ast

type t = {
  classes : Classes.t;
  strings : String_pool.t;
  roots : (int * int) list;  (** frame slot of a pointer variable -> root *)
  formals : int;
  fixed_roots : int;  (** `this` and the pointer variables *)
  fp : int;
  scalar_base : int;
  mutable temp_roots : int;
  mutable max_temp_roots : int;
  mutable temp_scalars : int;
  mutable max_temp_scalars : int;
}

(* Roots: `this`, then every pointer formal and local. *)
let create classes strings ~(formals : T.Var.t list) ~(locals : T.Var.t list) =
  let pointers = List.filter (fun (v : T.Var.t) -> Abi.is_pointer v.ty) in
  let roots =
    List.mapi
      (fun i (v : T.Var.t) -> (v.slot, i + 1))
      (pointers formals @ pointers locals)
  in
  let fp = 1 + List.length formals + List.length locals in
  {
    classes;
    strings;
    roots;
    formals = List.length formals;
    fixed_roots = 1 + List.length roots;
    fp;
    scalar_base = fp + 1;
    temp_roots = 0;
    max_temp_roots = 0;
    temp_scalars = 0;
    max_temp_scalars = 0;
  }

let load_root env root = Asm.local_get env.fp ^ Asm.load (Abi.root_offset root)
let this env = load_root env 0

let root_of env (v : T.Var.t) =
  match List.assoc_opt v.slot env.roots with
  | Some root -> root
  | None -> invalid_arg ("Env.root_of: " ^ v.name)

(* A value parked while later operands are evaluated. *)
type held = Root of int | Scalar of int

let hold env ty =
  if Abi.is_pointer ty then (
    let root = env.fixed_roots + env.temp_roots in
    env.temp_roots <- env.temp_roots + 1;
    env.max_temp_roots <- max env.max_temp_roots env.temp_roots;
    Root root)
  else
    let local = env.scalar_base + env.temp_scalars in
    env.temp_scalars <- env.temp_scalars + 1;
    env.max_temp_scalars <- max env.max_temp_scalars env.temp_scalars;
    Scalar local

let park env held value =
  match held with
  | Root root -> Asm.local_get env.fp ^ value ^ Asm.store (Abi.root_offset root)
  | Scalar local -> value ^ Asm.local_set local

let unpark env = function
  | Root root -> load_root env root
  | Scalar local -> Asm.local_get local

(* Temporaries claimed while [emit] runs are released afterwards. *)
let with_temps env emit =
  let roots = env.temp_roots and scalars = env.temp_scalars in
  let text = emit () in
  env.temp_roots <- roots;
  env.temp_scalars <- scalars;
  text

(* How many roots and wasm locals the finished function needs. *)
let roots env = env.fixed_roots + env.max_temp_roots
let scalar_temps env = env.max_temp_scalars
