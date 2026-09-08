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

module Stmt = struct
  type t

  let sexp_of_t (_ : t) = failwith "statement generation is not implemented"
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
