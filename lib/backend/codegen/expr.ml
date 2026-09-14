open Wasm
module T = Liveoak_sema.Typed_ast

let binary : T.Expr.binop -> Instr.t list = function
  | Iadd -> [ Add ]
  | Isub -> [ Sub ]
  | Imul -> [ Mul ]
  | Idiv -> [ Call "lo.idiv" ]
  | Imod -> [ Call "lo.imod" ]
  | Ilt -> [ Lt_s ]
  | Igt -> [ Gt_s ]
  | Ieq | Req -> [ Eq ]
  | And | Or -> invalid_arg "Expr.binary: short-circuit operator"
  | Sconcat -> [ Call "lo_string_concat" ]
  | Srepeat -> [ Call "lo_string_repeat" ]
  | Seq -> [ Call "lo_string_compare"; Eqz ]
  | Slt -> [ Call "lo_string_compare"; Instr.int 0; Lt_s ]
  | Sgt -> [ Call "lo_string_compare"; Instr.int 0; Gt_s ]

let rec emit frame (e : T.Expr.t) : Instr.t list =
  match e.desc with
  | Lit (LInt n) -> [ Const n ]
  | Lit (LBool b) -> [ Instr.int (if b then 1 else 0) ]
  | Lit (LString "") -> [ Address Abi_constants.empty_string ]
  | Lit (LString s) ->
      Literals.push (Frame.literals frame) s @ [ Instr.Call "lo_string_new" ]
  | Var (Local v) -> Frame.read frame v
  | Var (Field f) ->
      Frame.this frame @ [ Instr.Load (Abi_constants.field_offset f.index) ]
  | Var (Global g) -> [ Address (Abi_constants.global_symbol g) ]
  | This -> Frame.this frame
  | Null -> [ Instr.int 0 ]
  | New (target, actuals) -> Construct.emit ~expr:emit frame target actuals
  | MethodCall c -> Call.emit ~expr:emit frame c
  | Unary (Ineg, x) -> (Instr.int 0 :: emit frame x) @ [ Instr.Sub ]
  | Unary (Not, x) -> emit frame x @ [ Instr.Eqz ]
  | Unary (Srev, x) -> emit frame x @ [ Instr.Call "lo_string_reverse" ]
  (* & and | evaluate their right operand only when the left leaves the
     answer open. *)
  | Binary (And, l, r) ->
      emit frame l @ [ Instr.If (I32, emit frame r, [ Instr.int 0 ]) ]
  | Binary (Or, l, r) ->
      emit frame l @ [ Instr.If (I32, [ Instr.int 1 ], emit frame r) ]
  | Binary (op, l, r) ->
      Frame.with_temps frame (fun () ->
          let stores, loads =
            Operands.stage ~expr:emit frame [ Value l; Value r ]
          in
          stores @ loads @ binary op)
  | Cond (c, yes, no) ->
      emit frame c @ [ Instr.If (I32, emit frame yes, emit frame no) ]
  | Cast (Upcast, operand) -> emit frame operand
  | Cast (Downcast, operand) ->
      Frame.with_temps frame (fun () ->
          let stores, loads =
            Operands.stage ~always:true ~expr:emit frame [ Value operand ]
          in
          let target =
            match e.ty with
            | TClass name -> name
            | _ -> invalid_arg "Expr.emit: cast result is not a class"
          in
          stores @ loads
          @ [
              Instr.Address (Abi_constants.class_symbol target);
              Call "lo_cast_check";
            ])
  | InstanceOf (operand, target) ->
      Frame.with_temps frame (fun () ->
          let stores, loads =
            Operands.stage ~always:true ~expr:emit frame [ Value operand ]
          in
          stores @ loads
          @ [
              Instr.Address (Abi_constants.class_symbol target);
              Call "lo_instanceof";
            ])

let call = Call.emit ~expr:emit

let stage ?always frame operands =
  Operands.stage ?always ~expr:emit frame operands
