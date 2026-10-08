module Loir = Liveoak_ir.Loir

type nonterminal = Reg | Imm | Addr | Flags | Stmt

type value =
  | Reg_value of Mir.Vreg.t
  | Imm_value of int64
  | Addr_value of Mir.address
  | Flags_value of Mir.condition
  | Stmt_value

type leaf_kind = Val | Num | Sym

type pattern =
  | Nt of nonterminal
  | Leaf of leaf_kind
  | Op of operator * pattern list

and operator = { name : string; matches : Tree.operator -> bool }

type env = {
  emit : Mir.instr -> unit;
  result : Loir.ty -> Mir.Vreg.t;
  vreg_of_leaf : Tree.leaf -> Loir.ty -> Mir.Vreg.t;
  symbol_of_leaf : Tree.leaf -> string;
  finish : Mir.terminator -> unit;
}

type rule = {
  name : string;
  lhs : nonterminal;
  pattern : pattern;
  template : env -> Tree.t -> value list -> value;
}

let index = function Reg -> 0 | Imm -> 1 | Addr -> 2 | Flags -> 3 | Stmt -> 4

let string_of_nonterminal = function
  | Reg -> "Reg"
  | Imm -> "Imm"
  | Addr -> "Addr"
  | Flags -> "Flags"
  | Stmt -> "Stmt"

(* A node with the nonterminals its subtree derives from. *)
type labelled = { tree : Tree.t; kids : labelled list; derives : bool array }

let derives node nt = node.derives.(index nt)

let leaf_fits kind (leaf : Tree.leaf) =
  match (kind, leaf) with
  | Val, (Var _ | Temp _) | Num, Num _ | Sym, (Global _ | Str _) -> true
  | _ -> false

(* Where the pattern fits the node: the nodes it exposes with what it demands
   of each, left to right, and how many nodes it covers itself. *)
let rec fit pattern node =
  match (pattern, node.tree) with
  | Nt nt, _ -> if derives node nt then Some ([ (node, nt) ], 0) else None
  | Leaf kind, Tree.Leaf { leaf; _ } when leaf_fits kind leaf -> Some ([], 1)
  | Op (op, patterns), Tree.Node { op = actual; _ }
    when op.matches actual && List.compare_lengths patterns node.kids = 0 ->
      List.fold_left2
        (fun fitted pattern kid ->
          match (fitted, fit pattern kid) with
          | Some (exposed, covered), Some (exposed', covered') ->
              Some (exposed @ exposed', covered + covered')
          | _ -> None)
        (Some ([], 1))
        patterns node.kids
  | _ -> None

let is_chain rule = match rule.pattern with Nt _ -> true | _ -> false

let admit node rule =
  if derives node rule.lhs || Option.is_none (fit rule.pattern node) then false
  else (
    node.derives.(index rule.lhs) <- true;
    true)

(* Bottom-up. The chain rules rewrite one nonterminal of a node to another, so
   they run after the others, until nothing new is derivable; they form no
   cycle. *)
let rec label catalog tree =
  let kids =
    match tree with
    | Tree.Leaf _ -> []
    | Node { kids; _ } -> List.map (label catalog) kids
  in
  let node = { tree; kids; derives = Array.make 5 false } in
  let chains, bases = List.partition is_chain catalog in
  List.iter (fun rule -> ignore (admit node rule)) bases;
  let rec close () =
    if
      List.fold_left
        (fun changed rule -> admit node rule || changed)
        false chains
    then close ()
  in
  close ();
  node

(* The fitting rule for the nonterminal that covers the most nodes. *)
let choose catalog node nt =
  List.fold_left
    (fun best rule ->
      if rule.lhs <> nt then best
      else
        match (fit rule.pattern node, best) with
        | Some (_, covered), Some (_, best_covered) when covered <= best_covered
          ->
            best
        | Some (_, covered), _ -> Some (rule, covered)
        | None, _ -> best)
    None catalog
  |> Option.map fst

let rec reduce catalog env ~target node nt =
  match choose catalog node nt with
  | None ->
      invalid_arg
        (Format.asprintf "instruction selection: no %s rule for %a"
           (string_of_nonterminal nt) Tree.pp node.tree)
  | Some rule ->
      let exposed, _ = Option.get (fit rule.pattern node) in
      let values =
        List.map
          (fun (node, nt) -> reduce catalog env ~target:None node nt)
          exposed
      in
      rule.template (env ~target) node.tree values

let select ~catalog ~env ?target tree nt =
  reduce catalog env ~target (label catalog tree) nt

let string_of_leaf_kind = function Val -> "val" | Num -> "num" | Sym -> "sym"

let rec pp_pattern ppf = function
  | Nt nt -> Format.pp_print_string ppf (string_of_nonterminal nt)
  | Leaf kind -> Format.pp_print_string ppf (string_of_leaf_kind kind)
  | Op (op, []) -> Format.pp_print_string ppf op.name
  | Op (op, patterns) ->
      Format.fprintf ppf "%s(%a)" op.name
        (Format.pp_print_list
           ~pp_sep:(fun ppf () -> Format.pp_print_string ppf ", ")
           pp_pattern)
        patterns
