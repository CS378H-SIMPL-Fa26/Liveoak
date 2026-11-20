module Loir = Liveoak_ir.Loir
open Tiling

(* ------------------------------------------------------------------------ *)
(* Operators and patterns                                                    *)

let operator name matches = { name; matches }

let binary name op =
  operator name (function Tree.Binary op' -> op = op' | _ -> false)

let unary name op =
  operator name (function Tree.Unary op' -> op = op' | _ -> false)

let add = binary "+int" Loir.Instr.Iadd
let sub = binary "-int" Loir.Instr.Isub
let mul = binary "*int" Loir.Instr.Imul
let div = binary "/int" Loir.Instr.Idiv
let rem = binary "%int" Loir.Instr.Imod
let neg = unary "neg" Loir.Instr.Ineg
let not_ = unary "!" Loir.Instr.Not

let rel =
  operator "rel" (function
    | Tree.Binary (Ilt | Igt | Ieq | Req) -> true
    | _ -> false)

let address = operator "+ptr" (function Tree.Address -> true | _ -> false)
let load = operator "load" (function Tree.Load -> true | _ -> false)
let store = operator "store" (function Tree.Store -> true | _ -> false)
let cbr = operator "cbr" (function Tree.Branch _ -> true | _ -> false)
let ret = operator "ret" (function Tree.Return -> true | _ -> false)
let memory = Op (load, [ Nt Addr ])

(* ------------------------------------------------------------------------ *)
(* What templates read                                                       *)

let fail what = invalid_arg ("instruction selection: expected " ^ what)
let reg = function Reg_value v -> v | _ -> fail "a register"
let imm = function Imm_value n -> n | _ -> fail "an immediate"
let addr = function Addr_value a -> a | _ -> fail "an address"
let flags = function Flags_value c -> c | _ -> fail "flags"
let single = function [ a ] -> a | _ -> fail "one operand"
let pair = function [ a; b ] -> (a, b) | _ -> fail "two operands"
let ty : Tree.t -> Loir.ty = function Leaf { ty; _ } | Node { ty; _ } -> ty

let leaf : Tree.t -> Tree.leaf = function
  | Leaf { leaf; _ } -> leaf
  | Node _ -> fail "a leaf"

let kid n : Tree.t -> Tree.t = function
  | Node { kids; _ } -> List.nth kids n
  | Leaf _ -> fail "a node"

(* The condition a relation's compare leaves for its left operand. *)
let condition : Tree.t -> Mir.condition = function
  | Node { op = Binary Ilt; _ } -> Lt
  | Node { op = Binary Igt; _ } -> Gt
  | Node { op = Binary (Ieq | Req); _ } -> Eq
  | _ -> fail "a relation"

let labels : Tree.t -> Loir.label * Loir.label = function
  | Node { op = Branch { if_true; if_false }; _ } -> (if_true, if_false)
  | _ -> fail "a branch"

let rule name lhs pattern template = { name; lhs; pattern; template }

(* A rule whose template computes one instruction into the result register. *)
let into name pattern instr =
  rule name Reg pattern (fun env tree values ->
      let dst = env.result (ty tree) in
      env.emit (instr dst values);
      Reg_value dst)

let alu op lhs rhs dst = Mir.Alu { op; dst; lhs; rhs }

(* ------------------------------------------------------------------------ *)
(* Data movement and addresses                                               *)

let data =
  [
    rule "(in a register)" Reg (Leaf Val) (fun env tree _ ->
        Reg_value (env.vreg_of_leaf (leaf tree) (ty tree)));
    rule "(a base)" Addr (Leaf Val) (fun env tree _ ->
        Addr_value (Base (env.vreg_of_leaf (leaf tree) (ty tree), 0)));
    rule "(an immediate)" Imm (Leaf Num) (fun _ tree _ ->
        match leaf tree with Num n -> Imm_value n | _ -> fail "a number");
    into "mov r, imm" (Nt Imm) (fun dst values ->
        Mov { dst; src = Imm (imm (single values)) });
    rule "lea r, [rip + symbol]" Reg (Leaf Sym) (fun env tree _ ->
        let dst = env.result (ty tree) in
        env.emit (Lea { dst; src = Rip (env.symbol_of_leaf (leaf tree)) });
        Reg_value dst);
    into "mov r, [b + d]" memory (fun dst values ->
        Mov { dst; src = Mem (addr (single values)) });
    rule "[r1 + imm]" Addr
      (Op (address, [ Nt Reg; Nt Imm ]))
      (fun _ _ values ->
        let base, disp = pair values in
        Addr_value (Base (reg base, Int64.to_int (imm disp))));
    into "lea r, [b + d]" (Nt Addr) (fun dst values ->
        Lea { dst; src = addr (single values) });
    rule "mov [b + d], imm" Stmt
      (Op (store, [ Nt Addr; Nt Imm ]))
      (fun env tree values ->
        let a, n = pair values in
        env.emit
          (Store { dst = addr a; src = Imm (imm n); ty = ty (kid 1 tree) });
        Stmt_value);
    rule "mov [b + d], r2" Stmt
      (Op (store, [ Nt Addr; Nt Reg ]))
      (fun env tree values ->
        let a, r = pair values in
        env.emit
          (Store { dst = addr a; src = Reg (reg r); ty = ty (kid 1 tree) });
        Stmt_value);
  ]

(* ------------------------------------------------------------------------ *)
(* Arithmetic                                                                *)

(* [op r1, imm], and [op r2, imm] for an operator that commutes. *)
let immediate_forms op name alu_op ~commutes =
  into
    (Printf.sprintf "%s r1, imm" name)
    (Op (op, [ Nt Reg; Nt Imm ]))
    (fun dst values ->
      let lhs, rhs = pair values in
      alu alu_op (reg lhs) (Imm (imm rhs)) dst)
  ::
  (if commutes then
     [
       into
         (Printf.sprintf "%s r2, imm" name)
         (Op (op, [ Nt Imm; Nt Reg ]))
         (fun dst values ->
           let lhs, rhs = pair values in
           alu alu_op (reg rhs) (Imm (imm lhs)) dst);
     ]
   else [])

(* [op r1, [b + d]] and [op r1, r2]. *)
let register_forms op name alu_op =
  [
    into
      (Printf.sprintf "%s r1, [b + d]" name)
      (Op (op, [ Nt Reg; memory ]))
      (fun dst values ->
        let lhs, rhs = pair values in
        alu alu_op (reg lhs) (Mem (addr rhs)) dst);
    into
      (Printf.sprintf "%s r1, r2" name)
      (Op (op, [ Nt Reg; Nt Reg ]))
      (fun dst values ->
        let lhs, rhs = pair values in
        alu alu_op (reg lhs) (Reg (reg rhs)) dst);
  ]

(* The three-operand [imul] overwrites nothing it reads. *)
let multiply_immediate =
  [
    into "imul r, r1, imm"
      (Op (mul, [ Nt Reg; Nt Imm ]))
      (fun dst values ->
        let src, n = pair values in
        Imul_imm { dst; src = Reg (reg src); imm = imm n });
    into "imul r, r2, imm"
      (Op (mul, [ Nt Imm; Nt Reg ]))
      (fun dst values ->
        let n, src = pair values in
        Imul_imm { dst; src = Reg (reg src); imm = imm n });
  ]

let divide name op division =
  into name
    (Op (op, [ Nt Reg; Nt Reg ]))
    (fun dst values ->
      let lhs, rhs = pair values in
      Div { op = division; dst; lhs = reg lhs; rhs = reg rhs })

let arithmetic =
  immediate_forms add "add" Add ~commutes:true
  @ register_forms add "add" Add
  @ immediate_forms sub "sub" Sub ~commutes:false
  @ register_forms sub "sub" Sub
  @ multiply_immediate
  @ register_forms mul "imul" Imul
  @ [
      divide "(guarded) cdq; idiv r2" div Quotient;
      divide "(guarded) cdq; idiv r2; mov r, edx" rem Remainder;
      into "neg r1"
        (Op (neg, [ Nt Reg ]))
        (fun dst values -> Neg { dst; src = reg (single values) });
      into "xor r1, 1"
        (Op (not_, [ Nt Reg ]))
        (fun dst values -> alu Xor (reg (single values)) (Imm 1L) dst);
    ]

(* ------------------------------------------------------------------------ *)
(* Comparison and control                                                    *)

let compare name patterns operands ~cond =
  rule name Flags
    (Op (rel, patterns))
    (fun env tree values ->
      let lhs, rhs = operands (pair values) in
      env.emit (Cmp { lhs; rhs });
      Flags_value (cond (condition tree)))

let comparison =
  [
    compare "cmp r1, imm" [ Nt Reg; Nt Imm ]
      (fun (lhs, rhs) -> (reg lhs, Mir.Imm (imm rhs)))
      ~cond:Fun.id;
    compare "cmp r2, imm" [ Nt Imm; Nt Reg ]
      (fun (lhs, rhs) -> (reg rhs, Mir.Imm (imm lhs)))
      ~cond:Mir.swap;
    compare "cmp r1, [b + d]" [ Nt Reg; memory ]
      (fun (lhs, rhs) -> (reg lhs, Mir.Mem (addr rhs)))
      ~cond:Fun.id;
    compare "cmp r1, r2" [ Nt Reg; Nt Reg ]
      (fun (lhs, rhs) -> (reg lhs, Mir.Reg (reg rhs)))
      ~cond:Fun.id;
    rule "(the negated condition)" Flags
      (Op (not_, [ Nt Flags ]))
      (fun _ _ values -> Flags_value (Mir.negate (flags (single values))));
    into "setcc r; movzx r, r" (Nt Flags) (fun dst values ->
        Setcc { cond = flags (single values); dst });
  ]

let terminate name pattern terminator =
  rule name Stmt pattern (fun env tree values ->
      terminator env tree values;
      Stmt_value)

let control =
  [
    terminate "jcc L"
      (Op (cbr, [ Nt Flags ]))
      (fun env tree values ->
        let if_true, if_false = labels tree in
        env.finish (Jcc { cond = flags (single values); if_true; if_false }));
    terminate "test r, r; jne L"
      (Op (cbr, [ Nt Reg ]))
      (fun env tree values ->
        let if_true, if_false = labels tree in
        env.emit (Test (reg (single values)));
        env.finish (Jcc { cond = Ne; if_true; if_false }));
    terminate "ret"
      (Op (ret, []))
      (fun env _ _ -> env.finish (Ret { value = None; keep = [] }));
    terminate "ret imm"
      (Op (ret, [ Nt Imm ]))
      (fun env _ values ->
        env.finish (Ret { value = Some (Imm (imm (single values))); keep = [] }));
    terminate "ret r1"
      (Op (ret, [ Nt Reg ]))
      (fun env _ values ->
        env.finish (Ret { value = Some (Reg (reg (single values))); keep = [] }));
  ]

let rules = data @ arithmetic @ comparison @ control
