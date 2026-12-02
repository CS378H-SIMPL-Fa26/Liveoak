module Loir = Liveoak_ir.Loir
module Live = Liveoak_ir.Loir_liveness
open Assembly

(* Every LOIR value has a stable home. Only traced pointers that are live at a
   safepoint occupy roots; every other value, including a pointer the collector
   can never observe and any address, remains an ordinary wasm local. *)
type place = Slot of int | Local of int
type root = { slot : int; value : Live.Value.t; parameter : int option }

type t = {
  func : Loir.Func.t;
  vars : (string * place) list;
  temps : (string * place) list;
  roots : root list;
  fp : int;
  result : int;
  local_count : int;
}

let of_function (func : Loir.Func.t) ~at_safepoints =
  let next_local = ref (List.length func.params) in
  let roots = ref [] in
  let next_root = ref 0 in
  let allocate value parameter ty =
    if ty = Loir.TPtr && Live.Value_set.mem value at_safepoints then (
      let slot = !next_root in
      incr next_root;
      roots := { slot; value; parameter } :: !roots;
      Slot slot)
    else
      match parameter with
      | Some index -> Local index
      | None ->
          let index = !next_local in
          incr next_local;
          Local index
  in
  let params =
    List.mapi
      (fun i (name, ty) -> (name, allocate (Var name) (Some i) ty))
      func.params
  in
  let locals =
    List.map (fun (name, ty) -> (name, allocate (Var name) None ty)) func.locals
  in
  let temps =
    List.map (fun (name, ty) -> (name, allocate (Temp name) None ty)) func.temps
  in
  let fp = !next_local in
  {
    func;
    vars = params @ locals;
    temps;
    roots = List.rev !roots;
    fp;
    result = fp + 1;
    local_count = fp + 2 - List.length func.params;
  }

let var frame name = List.assoc name frame.vars
let temp frame name = List.assoc name frame.temps
let result frame = Local frame.result
let local_get n = "local.get " ^ string_of_int n
let i32 n = "i32.const " ^ string_of_int n

let read frame = function
  | Local n -> [ local_get n ]
  | Slot n ->
      [
        local_get frame.fp;
        "i32.load " ^ string_of_int (Abi_constants.root_offset n);
      ]

let write frame place value =
  match place with
  | Local n -> value @ [ "local.set " ^ string_of_int n ]
  | Slot n ->
      (local_get frame.fp :: value)
      @ [ "i32.store " ^ string_of_int (Abi_constants.root_offset n) ]

let clear frame values =
  List.concat_map
    (fun root ->
      if Live.Value_set.mem root.value values then
        write frame (Slot root.slot) [ i32 0 ]
      else [])
    frame.roots

let define frame ~live body : Func.t =
  let size = Abi_constants.frame_size (List.length frame.roots) in
  let framed = frame.roots <> [] in
  let prologue =
    if not framed then []
    else
      [
        "global.get " ^ Abi_constants.stack_pointer;
        i32 size;
        "i32.sub";
        "local.tee " ^ string_of_int frame.fp;
        "global.set " ^ Abi_constants.stack_pointer;
        local_get frame.fp;
        i32 (List.length frame.roots);
        "i32.store 4";
      ]
      @ List.concat_map
          (fun root ->
            let initial =
              if Live.Value_set.mem root.value live then
                Option.fold ~none:(i32 0) ~some:local_get root.parameter
              else i32 0
            in
            write frame (Slot root.slot) [ initial ])
          frame.roots
      @ [ local_get frame.fp; "call lo_push_frame" ]
  in
  {
    symbol = frame.func.name;
    signature =
      {
        params = List.length frame.func.params;
        results = (if frame.func.ret = Loir.TVoid then 0 else 1);
      };
    locals = frame.local_count;
    body =
      (prologue @ Body.block body
      @ (if not framed then []
         else
           [
             "call lo_pop_frame";
             local_get frame.fp;
             i32 size;
             "i32.add";
             "global.set " ^ Abi_constants.stack_pointer;
           ])
      @ if frame.func.ret = Loir.TVoid then [] else [ local_get frame.result ]);
  }
