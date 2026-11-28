module Loir = Liveoak_ir.Loir
module I = Loir.Instr
module O = Loir.Operand

type leaf =
  | Var of Loir.var
  | Temp of Loir.temp
  | Num of int64
  | Global of string
  | Str of string

type dest = To_var of Loir.var | To_temp of Loir.temp

type operator =
  | Binary of Loir.Instr.binop
  | Unary of Loir.Instr.unop
  | Address
  | Load
  | Store
  | Move of dest
  | Branch of { if_true : Loir.label; if_false : Loir.label }
  | Return

type t =
  | Leaf of { leaf : leaf; ty : Loir.ty }
  | Node of { op : operator; kids : t list; ty : Loir.ty }

type statement = Tree of t | Fixed of Loir.Instr.t

type exit =
  | Exit_tree of t
  | Jump of Loir.label
  | Abort of { callee : string; args : Loir.Operand.t list }

type block = {
  label : Loir.label;
  statements : statement list;
  exit : exit;
  keep : Loir.var list;
}

let leaf_of_operand ~ty_of_var ~ty_of_temp operand =
  let leaf leaf ty = Leaf { leaf; ty } in
  match operand with
  | O.Var name -> leaf (Var name) (ty_of_var name)
  | Temp name -> leaf (Temp name) (ty_of_temp name)
  | Int n -> leaf (Num (Int64.of_int32 n)) TInt
  | Bool b -> leaf (Num (if b then 1L else 0L)) TBool
  | Null -> leaf (Num 0L) TPtr
  | Global symbol -> leaf (Global symbol) TPtr
  | Str bytes -> leaf (Str bytes) TPtr

let node op kids ty = Node { op; kids; ty }
let statement op kids = node op kids TVoid

let binary_ty : I.binop -> Loir.ty = function
  | Iadd | Isub | Imul | Idiv | Imod -> TInt
  | Ilt | Igt | Ieq | Req -> TBool

let unary_ty : I.unop -> Loir.ty = function Ineg -> TInt | Not -> TBool

let address base offset =
  node Address
    [
      base;
      Leaf { leaf = Num (Int64.of_int (Abi.offset_bytes offset)); ty = TInt };
    ]
    TAddr

(* How often each temporary is read, across the whole function. *)
let read_counts (f : Loir.Func.t) =
  let counts = Hashtbl.create 64 in
  let read = function
    | O.Temp name ->
        Hashtbl.replace counts name
          (1 + Option.value (Hashtbl.find_opt counts name) ~default:0)
    | _ -> ()
  in
  List.iter
    (fun (block : Loir.Block.t) ->
      List.iter
        (function
          | I.Binary { lhs; rhs; _ } -> List.iter read [ lhs; rhs ]
          | Unary { operand; _ } -> read operand
          | Copy { src; _ } -> read src
          | Load { base; _ } -> read base
          | Store { base; value; _ } | Gc_write_barrier { base; value; _ } ->
              List.iter read [ base; value ]
          | Call { args; _ } -> List.iter read args
          | Call_indirect { callee; args; _ } -> List.iter read (callee :: args)
          | Nullcheck { ptr; _ } -> read ptr
          | Source_line _ | Keep_alive _ -> ())
        block.instrs;
      match block.terminator with
      | Loir.Terminator.Br _ | Ret None -> ()
      | Cbr { cond; _ } -> read cond
      | Ret (Some operand) -> read operand
      | Abort { args; _ } -> List.iter read args
      | Suspend { value; _ } | Switch { value; _ } -> read value)
    f.blocks;
  fun name -> Option.value (Hashtbl.find_opt counts name) ~default:0

let types (f : Loir.Func.t) =
  let table bindings =
    let t = Hashtbl.create 32 in
    List.iter (fun (name, ty) -> Hashtbl.replace t name ty) bindings;
    fun name ->
      match Hashtbl.find_opt t name with
      | Some ty -> ty
      | None -> invalid_arg ("native trees: undeclared " ^ name)
  in
  (table (f.params @ f.locals), table f.temps)

(* One block's regrowth. [pending] holds the folded-in-waiting definitions,
   the most recent first; [out] the statements so far, the latest first. *)
let build_block ~ty_of_var ~ty_of_temp ~reads (block : Loir.Block.t) =
  let leaf = leaf_of_operand ~ty_of_var ~ty_of_temp in
  let pending = ref [] in
  let out = ref [] in
  let keep = ref [] in
  let materialize (temp, tree) =
    out := Tree (statement (Move (To_temp temp)) [ tree ]) :: !out
  in
  (* Settle what nothing consumed, oldest first, before the code that follows. *)
  let flush () =
    List.iter materialize (List.rev !pending);
    pending := []
  in
  (* Operands right to left: the last one read was the last one defined. *)
  let consume operands =
    let take operand =
      match (operand, !pending) with
      | O.Temp name, (top, tree) :: rest when String.equal name top ->
          pending := rest;
          tree
      | _ -> leaf operand
    in
    List.rev (List.map take (List.rev operands))
  in
  let define dest tree =
    if reads dest = 1 then pending := (dest, tree) :: !pending
    else (
      flush ();
      materialize (dest, tree))
  in
  let root op kids =
    flush ();
    out := Tree (statement op kids) :: !out
  in
  List.iter
    (function
      | I.Binary { dest; op; lhs; rhs } ->
          define dest (node (Binary op) (consume [ lhs; rhs ]) (binary_ty op))
      | Unary { dest; op; operand } ->
          define dest (node (Unary op) (consume [ operand ]) (unary_ty op))
      | Load { dest; base; offset } -> (
          match consume [ base ] with
          | [ base ] ->
              define dest (node Load [ address base offset ] (ty_of_temp dest))
          | _ -> assert false)
      | Copy { dest; src } -> (
          match consume [ src ] with
          | [ src ] -> root (Move (To_var dest)) [ src ]
          | _ -> assert false)
      | Store { base; offset; value } -> (
          match consume [ base; value ] with
          | [ base; value ] -> root Store [ address base offset; value ]
          | _ -> assert false)
      | ( Gc_write_barrier _ | Call _ | Call_indirect _ | Nullcheck _
        | Source_line _ ) as fixed ->
          flush ();
          out := Fixed fixed :: !out
      (* The exit reads these; nothing runs between, so pending definitions
         still fold into it. *)
      | Keep_alive vars -> keep := !keep @ vars)
    block.instrs;
  let exit =
    match block.terminator with
    | Suspend _ ->
        invalid_arg "native selection: a suspension survived the generator pass"
    | Switch _ -> invalid_arg "native selection: a switch survived Loir_switch"
    | Loir.Terminator.Br label ->
        flush ();
        Jump label
    | Cbr { cond; if_true; if_false } -> (
        match consume [ cond ] with
        | [ cond ] ->
            flush ();
            Exit_tree (statement (Branch { if_true; if_false }) [ cond ])
        | _ -> assert false)
    | Ret None ->
        flush ();
        Exit_tree (statement Return [])
    | Ret (Some value) ->
        let kids = consume [ value ] in
        flush ();
        Exit_tree (statement Return kids)
    | Abort { callee; args } ->
        flush ();
        Abort { callee; args }
  in
  (match (exit, !keep) with
  | _, [] | Exit_tree (Node { op = Return; _ }), _ | Abort _, _ -> ()
  | _ -> invalid_arg "native trees: a keep-alive before a branch");
  { label = block.label; statements = List.rev !out; exit; keep = !keep }

let build (f : Loir.Func.t) =
  let ty_of_var, ty_of_temp = types f in
  let reads = read_counts f in
  List.map (build_block ~ty_of_var ~ty_of_temp ~reads) f.blocks

let string_of_binop : I.binop -> string = function
  | Iadd -> "+int"
  | Isub -> "-int"
  | Imul -> "*int"
  | Idiv -> "/int"
  | Imod -> "%int"
  | Ilt -> "<"
  | Igt -> ">"
  | Ieq -> "="
  | Req -> "=ptr"

let string_of_operator = function
  | Binary op -> string_of_binop op
  | Unary Ineg -> "neg"
  | Unary Not -> "!"
  | Address -> "+ptr"
  | Load -> "load"
  | Store -> "store"
  | Move (To_var name) -> "move " ^ name
  | Move (To_temp name) -> "move " ^ name
  | Branch { if_true; if_false } -> Printf.sprintf "cbr %s %s" if_true if_false
  | Return -> "ret"

let rec pp ppf = function
  | Leaf { leaf = Var name | Temp name; _ } -> Format.pp_print_string ppf name
  | Leaf { leaf = Num n; _ } -> Format.fprintf ppf "%Ld" n
  | Leaf { leaf = Global symbol; _ } -> Format.fprintf ppf "@%s" symbol
  | Leaf { leaf = Str bytes; _ } -> Format.fprintf ppf "@%S" bytes
  | Node { op; kids; _ } ->
      Format.fprintf ppf "@[<hov 1>(%s" (string_of_operator op);
      List.iter (Format.fprintf ppf "@ %a" pp) kids;
      Format.fprintf ppf ")@]"
