open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Sexplib

(* Make Wasm division total: [x / 0 = -1], [x % 0 = x], and overflow wraps. *)
let integer_helpers =
  [
    Sexp.of_string
      {|(func $lo.idiv (param $x i32) (param $y i32) (result i32)
          (if (result i32) (i32.eqz (local.get $y))
            (then (i32.const -1))
            (else
              (if (result i32)
                (i32.and
                  (i32.eq (local.get $x) (i32.const -2147483648))
                  (i32.eq (local.get $y) (i32.const -1)))
                (then (local.get $x))
                (else (i32.div_s (local.get $x) (local.get $y)))))))|};
    Sexp.of_string
      {|(func $lo.imod (param $x i32) (param $y i32) (result i32)
          (if (result i32) (i32.eqz (local.get $y))
            (then (local.get $x))
            (else (i32.rem_s (local.get $x) (local.get $y)))))|};
  ]

module Var_decl = struct
  type t = { scope : Symtab.scope; name : string; slot : int; vty : Ast.ty }

  let sexp_of_t t =
    Sexp.List
      [
        Sexp.Atom "local";
        Sexp.Atom ("$" ^ Int.to_string t.slot);
        Sexp.Atom "i32";
      ]
end

module Expr = struct
  type t = { desc : Typed_ast.expr_kind; ty : Ast.ty }

  let create
      ({ desc : Typed_ast.expr_kind; ty : Ast.ty; eloc : Loc.t } :
        Typed_ast.expr) =
    { desc; ty }

  let i32_const n =
    Sexp.List [ Sexp.Atom "i32.const"; Sexp.Atom (Int32.to_string n) ]

  (* Runtime functions are linked later; string values are object pointers. *)
  let runtime_call name args =
    Sexp.List (Sexp.Atom "call" :: Sexp.Atom ("$" ^ name) :: args)

  let unop_expr_sexp unop expr_sexp =
    match (unop : Typed_ast.unop) with
    | Ineg -> Sexp.List [ Sexp.Atom "i32.sub"; i32_const 0l; expr_sexp ]
    | Not -> Sexp.List [ Sexp.Atom "i32.eqz"; expr_sexp ]
    | Srev -> runtime_call "lo_string_reverse" [ expr_sexp ]

  let binop_expr_sexp typed_op lhs_sexp rhs_sexp =
    match (typed_op : Typed_ast.binop) with
    | Iadd -> Sexp.List [ Sexp.Atom "i32.add"; lhs_sexp; rhs_sexp ]
    | Isub -> Sexp.List [ Sexp.Atom "i32.sub"; lhs_sexp; rhs_sexp ]
    | Imul -> Sexp.List [ Sexp.Atom "i32.mul"; lhs_sexp; rhs_sexp ]
    | Idiv -> runtime_call "lo.idiv" [ lhs_sexp; rhs_sexp ]
    | Imod -> runtime_call "lo.imod" [ lhs_sexp; rhs_sexp ]
    | Ilt -> Sexp.List [ Sexp.Atom "i32.lt_s"; lhs_sexp; rhs_sexp ]
    | Igt -> Sexp.List [ Sexp.Atom "i32.gt_s"; lhs_sexp; rhs_sexp ]
    | Ieq | Beq -> Sexp.List [ Sexp.Atom "i32.eq"; lhs_sexp; rhs_sexp ]
    | And -> Sexp.List [ Sexp.Atom "i32.and"; lhs_sexp; rhs_sexp ]
    | Or -> Sexp.List [ Sexp.Atom "i32.or"; lhs_sexp; rhs_sexp ]
    | Sconcat -> runtime_call "lo_string_concat" [ lhs_sexp; rhs_sexp ]
    | Srepeat -> runtime_call "lo_string_repeat" [ lhs_sexp; rhs_sexp ]
    | Slt ->
        Sexp.List
          [
            Sexp.Atom "i32.lt_s";
            runtime_call "lo_string_compare" [ lhs_sexp; rhs_sexp ];
            i32_const 0l;
          ]
    | Sgt ->
        Sexp.List
          [
            Sexp.Atom "i32.gt_s";
            runtime_call "lo_string_compare" [ lhs_sexp; rhs_sexp ];
            i32_const 0l;
          ]
    | Seq ->
        Sexp.List
          [
            Sexp.Atom "i32.eq";
            runtime_call "lo_string_compare" [ lhs_sexp; rhs_sexp ];
            i32_const 0l;
          ]

  let rec sexp_of_t t =
    match t.desc with
    | Lit (LInt i) -> i32_const i
    | Lit (LBool b) -> i32_const (if b then 1l else 0l)
    | Lit (LString _str) ->
        failwith "String literals require memory allocation strategy"
    | Var { slot; _ } ->
        Sexp.List
          [ Sexp.Atom "local.get"; Sexp.Atom ("$" ^ Int.to_string slot) ]
    | Unary (unop, expr) -> unop_expr_sexp unop (sexp_of_t (create expr))
    | Binary (binop, lhs, rhs) ->
        binop_expr_sexp binop (sexp_of_t (create lhs)) (sexp_of_t (create rhs))
    | Cond (c, t_branch, e_branch) ->
        Sexp.List
          [
            Sexp.Atom "if";
            Sexp.List [ Sexp.Atom "result"; Sexp.Atom "i32" ];
            sexp_of_t (create c);
            Sexp.List [ Sexp.Atom "then"; sexp_of_t (create t_branch) ];
            Sexp.List [ Sexp.Atom "else"; sexp_of_t (create e_branch) ];
          ]
    | Call (name, args) ->
        runtime_call name (List.map (fun arg -> sexp_of_t (create arg)) args)
end

(* [Stmt] and [Block] reference one another and are thus mutually recursive *)
module rec Stmt : sig
  type t
  val create : Typed_ast.stmt -> t
  val sexp_of_t : t -> Sexp.t

  module Block : sig
    type t = Stmt.t Nonempty.t
    val create : Typed_ast.block -> t
    val sexp_of_t : t -> Sexp.t list
  end
end = struct
  type t = { desc : Typed_ast.stmt_kind }

  let create ({desc ; sloc = _} : Typed_ast.stmt) =
    {desc}

  module Block = struct
    type nonrec t = t Nonempty.t
    let create  = Nonempty.map Stmt.create
    let sexp_of_t t = Nonempty.to_list (Nonempty.map Stmt.sexp_of_t t)
  end

  let sexp_of_t ({desc} : t) =
    match desc with
    | Assign ({slot; _}, ast_expr) ->
        let var_identifier = "$" ^ Int.to_string slot in
        let expr_sexp = Expr.sexp_of_t (Expr.create ast_expr) in
        Sexp.List [Sexp.Atom "local.set"; Sexp.Atom var_identifier; expr_sexp]
    | If (cond, t_block, e_block) ->
        let t_block_sexp = Block.sexp_of_t (Block.create t_block) in
        let e_block_sexp = Block.sexp_of_t (Block.create e_block) in
        Sexp.List [
          Sexp.Atom "if";
          Sexp.List [Sexp.Atom "result"; Sexp.Atom "i32"];
          Expr.sexp_of_t (Expr.create cond);
          Sexp.List (Sexp.Atom "then" :: t_block_sexp);
          Sexp.List (Sexp.Atom "else" :: e_block_sexp);
        ]
    | While (cond, block) ->
      let cond_sexp = Expr.sexp_of_t (Expr.create cond) in
      let block_sexp = Block.sexp_of_t (Block.create block) in
      Sexp.List [
        Sexp.Atom "block";
        Sexp.Atom "$break";
        Sexp.List [Sexp.Atom "result"; Sexp.Atom "i32"];
        Sexp.List ([
          Sexp.Atom "loop";
          Sexp.Atom "$loop";
          Sexp.List [
            (* if condition is false, branch to $break *)
            Sexp.Atom "if";
            Sexp.List [Sexp.Atom "i32.eqz"; cond_sexp];
            Sexp.List [
              Sexp.Atom "then";
              Sexp.List [
                Sexp.Atom "br";
                Sexp.Atom "$break";
                Sexp.List [ Sexp.Atom "i32.const"; Sexp.Atom "0" ]; (* default i32 return *)
              ];
            ];
          ]
        ]
        @ block_sexp
        @ [Sexp.List [Sexp.Atom "br"; Sexp.Atom "$loop"]])
      ]
    | Break -> Sexp.List [
          Sexp.Atom "br";
          Sexp.Atom "$break";
          Sexp.List [Sexp.Atom "i32.const"; Sexp.Atom "0"] (* Default i32 return *)
        ]
    | Return expr ->
      Sexp.List [Sexp.Atom "return"; Expr.sexp_of_t (Expr.create expr)]
    | Skip -> Sexp.List [Sexp.Atom "nop"]
end

module Method_decl = struct
  type t

  let create (_ : Typed_ast.method_decl) : t =
    failwith "method generation is not implemented"

  let sexp_of_t (_ : t) = failwith "method generation is not implemented"
end

module Program = struct
  type t = Method_decl.t list

  let create methods = List.map Method_decl.create methods

  let lo_entry =
    Sexp.of_string
      {|(func $lo_entry (result i32)
          (local $exit_code i32)
          (call $lo_runtime_init)
          (local.set $exit_code (call $main))
          (call $lo_runtime_shutdown)
          (local.get $exit_code))|}

  let sexp_of_t (program : t) =
    let methods = List.map Method_decl.sexp_of_t program in
    let module_items = integer_helpers @ methods @ [ lo_entry ] in
    Sexp.List (Sexp.Atom "module" :: module_items)
end

type t = { program : Program.t; symbol_table : Symtab.t }

let create (typed_ast : Typed_ast.t) (symbol_table : Symtab.t) : t =
  match typed_ast with
  | Typed_ast.Program methods ->
      { program = Program.create methods; symbol_table }

let sexp_of_t ({ program; _ } : t) = Program.sexp_of_t program
