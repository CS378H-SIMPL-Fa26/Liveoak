open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Wasm_asm

let user_symbol name = "lo.user." ^ name

module Var_decl = struct
  type t = { slot : int; vty : Ast.ty }

  let create (var : Typed_ast.var) = { slot = var.slot; vty = var.vty }
end

module Expr = struct
  type t = { desc : Typed_ast.expr_kind; ty : Ast.ty }

  let create (expr : Typed_ast.expr) = { desc = expr.desc; ty = expr.ty }

  let rec instructions { desc; ty = _ } =
    let binary left right operation =
      instructions (create left) @ instructions (create right) @ [ operation ]
    in
    match desc with
    | Typed_ast.Lit (Ast.LInt value) -> [ I32_const value ]
    | Typed_ast.Lit (Ast.LBool value) ->
        [ I32_const (if value then Int32.one else Int32.zero) ]
    | Typed_ast.Lit (Ast.LString value) ->
        [
          Data_address value;
          I32_const (Int32.of_int (String.length value));
          Call "lo_string_new";
        ]
    | Typed_ast.Var var -> [ Local_get var.slot ]
    | Typed_ast.Unary (Typed_ast.Ineg, operand) ->
        (I32_const Int32.zero :: instructions (create operand)) @ [ I32_sub ]
    | Typed_ast.Unary (Typed_ast.Not, operand) ->
        instructions (create operand) @ [ I32_eqz ]
    | Typed_ast.Unary (Typed_ast.Srev, operand) ->
        instructions (create operand) @ [ Call "lo_string_reverse" ]
    | Typed_ast.Binary (Typed_ast.Iadd, left, right) ->
        binary left right I32_add
    | Typed_ast.Binary (Typed_ast.Isub, left, right) ->
        binary left right I32_sub
    | Typed_ast.Binary (Typed_ast.Imul, left, right) ->
        binary left right I32_mul
    | Typed_ast.Binary (Typed_ast.Idiv, left, right) ->
        binary left right (Call "lo.idiv")
    | Typed_ast.Binary (Typed_ast.Imod, left, right) ->
        binary left right (Call "lo.imod")
    | Typed_ast.Binary (Typed_ast.Ieq, left, right)
    | Typed_ast.Binary (Typed_ast.Beq, left, right) ->
        binary left right I32_eq
    | Typed_ast.Binary (Typed_ast.Ilt, left, right) ->
        binary left right I32_lt_s
    | Typed_ast.Binary (Typed_ast.Igt, left, right) ->
        binary left right I32_gt_s
    | Typed_ast.Binary (Typed_ast.And, left, right) -> binary left right I32_and
    | Typed_ast.Binary (Typed_ast.Or, left, right) -> binary left right I32_or
    | Typed_ast.Binary (Typed_ast.Sconcat, left, right) ->
        binary left right (Call "lo_string_concat")
    | Typed_ast.Binary (Typed_ast.Srepeat, left, right) ->
        binary left right (Call "lo_string_repeat")
    | Typed_ast.Binary (Typed_ast.Seq, left, right) ->
        binary left right (Call "lo_string_compare") @ [ I32_eqz ]
    | Typed_ast.Binary (Typed_ast.Slt, left, right) ->
        binary left right (Call "lo_string_compare")
        @ [ I32_const Int32.zero; I32_lt_s ]
    | Typed_ast.Binary (Typed_ast.Sgt, left, right) ->
        binary left right (Call "lo_string_compare")
        @ [ I32_const Int32.zero; I32_gt_s ]
    | Typed_ast.Cond (condition, yes, no) ->
        instructions (create condition)
        @ [ If (Some I32, instructions (create yes), instructions (create no)) ]
    | Typed_ast.Call (name, arguments) ->
        List.concat_map
          (fun argument -> instructions (create argument))
          arguments
        @ [ Call (user_symbol name) ]
end

module Stmt = struct
  type t = { desc : Typed_ast.stmt_kind }
  type statement = t

  let create (stmt : Typed_ast.stmt) = { desc = stmt.desc }

  module Block = struct
    type t = Stmt_block of statement list

    let create block = Stmt_block (List.map create (Nonempty.to_list block))
  end

  type state = { mutable next_label : int }

  let fresh_label state =
    let label = state.next_label in
    state.next_label <- label + 1;
    label

  let rec instructions state break_target { desc } =
    match desc with
    | Typed_ast.Assign (var, value) ->
        Expr.instructions (Expr.create value) @ [ Local_set var.slot ]
    | Typed_ast.If (condition, yes, no) ->
        Expr.instructions (Expr.create condition)
        @ [
            If
              ( None,
                block_instructions state break_target yes,
                block_instructions state break_target no );
          ]
    | Typed_ast.While (condition, body) ->
        let break_label = fresh_label state in
        let loop_label = fresh_label state in
        [
          Block
            ( break_label,
              [
                Loop
                  ( loop_label,
                    Expr.instructions (Expr.create condition)
                    @ [ I32_eqz; Br_if break_label ]
                    @ block_instructions state (Some break_label) body
                    @ [ Br loop_label ] );
              ] );
        ]
    | Typed_ast.Break -> (
        match break_target with
        | Some label -> [ Br label ]
        | None -> failwith "Wasm.Stmt: break outside a loop")
    | Typed_ast.Return value ->
        Expr.instructions (Expr.create value) @ [ Return ]
    | Typed_ast.Skip -> [ Nop ]

  and block_instructions state break_target block =
    let (Block.Stmt_block statements) = Block.create block in
    List.concat_map (instructions state break_target) statements

  let instructions_of_block (Block.Stmt_block statements) =
    let state = { next_label = 0 } in
    List.concat_map (instructions state None) statements
end

module Method_decl = struct
  type t = {
    name : string;
    formals : Var_decl.t list;
    locals : Var_decl.t list;
    body : Stmt.Block.t;
  }

  let create (method_decl : Typed_ast.method_decl) =
    {
      name = method_decl.mname;
      formals = List.map Var_decl.create method_decl.formals;
      locals = List.map Var_decl.create method_decl.locals;
      body = Stmt.Block.create method_decl.body;
    }

  let validate_slots variables first_slot =
    List.iteri
      (fun index ({ Var_decl.slot; _ } : Var_decl.t) ->
        if slot <> first_slot + index then
          invalid_arg
            "Wasm.Method_decl: variables must occupy consecutive slots")
      variables

  let to_func { name; formals; locals; body } =
    validate_slots formals 0;
    validate_slots locals (List.length formals);
    {
      name = user_symbol name;
      parameter_count = List.length formals;
      local_count = List.length locals;
      result_count = 1;
      body = Stmt.instructions_of_block body @ [ Unreachable ];
    }
end

module Program = struct
  type t = Method_decl.t list

  let create methods = List.map Method_decl.create methods
  let functions methods = List.map Method_decl.to_func methods
end

let runtime name parameters results =
  {
    import_name = name;
    import_parameters = parameters;
    import_results = results;
  }

let runtime_imports =
  [
    runtime "lo_runtime_init" 0 0;
    runtime "lo_runtime_shutdown" 0 0;
    runtime "lo_string_new" 2 1;
    runtime "lo_string_concat" 2 1;
    runtime "lo_string_repeat" 2 1;
    runtime "lo_string_compare" 2 1;
    runtime "lo_string_reverse" 1 1;
  ]

(* LiveOak makes division and remainder total, while the corresponding Wasm
   instructions trap on division by zero and signed division overflow. *)
let integer_helpers =
  [
    {
      name = "lo.idiv";
      parameter_count = 2;
      local_count = 0;
      result_count = 1;
      body =
        [
          Local_get 1;
          I32_eqz;
          If
            ( Some I32,
              [ I32_const Int32.minus_one ],
              [
                Local_get 0;
                I32_const Int32.min_int;
                I32_eq;
                Local_get 1;
                I32_const Int32.minus_one;
                I32_eq;
                I32_and;
                If
                  ( Some I32,
                    [ Local_get 0 ],
                    [ Local_get 0; Local_get 1; I32_div_s ] );
              ] );
        ];
    };
    {
      name = "lo.imod";
      parameter_count = 2;
      local_count = 0;
      result_count = 1;
      body =
        [
          Local_get 1;
          I32_eqz;
          If (Some I32, [ Local_get 0 ], [ Local_get 0; Local_get 1; I32_rem_s ]);
        ];
    };
  ]

let entry =
  {
    name = "lo_entry";
    parameter_count = 0;
    local_count = 1;
    result_count = 1;
    body =
      [
        Call "lo_runtime_init";
        Call (user_symbol "main");
        Local_set 0;
        Call "lo_runtime_shutdown";
        Local_get 0;
      ];
  }

type t = { program : Program.t; symbol_table : Symtab.t }

let create (Typed_ast.Program methods) symbol_table =
  { program = Program.create methods; symbol_table }

let to_string { program; symbol_table = _ } =
  Wasm_asm.to_string ~imports:runtime_imports
    (integer_helpers @ Program.functions program @ [ entry ])

let write channel wasm = output_string channel (to_string wasm)
