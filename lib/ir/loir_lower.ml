open Loir
open Loir_builder
module T = Liveoak_sema.Typed_ast

(* x86-64 objects have a 16-byte header and 8-byte field slots. *)
let field_offset index = 16 + (8 * index)
let descriptor_vtable_offset = 48
let vtable_slot_offset index = 8 * index

let lower_ty : Liveoak_frontend.Ast.ty -> ty = function
  | TInt -> TInt
  | TBool -> TBool
  | TString | TClass _ | TNull -> TPtr
  | TVoid -> TVoid

let lower_class layout (c : T.Class.t) =
  {
    name = c.name;
    parent = c.parent;
    fields =
      List.map
        (fun (f : T.Field.t) ->
          {
            Field.owner = f.owner;
            name = f.name;
            ty = lower_ty f.ty;
            offset = field_offset f.index;
          })
        (Layout.fields layout c.name);
    vtable =
      List.map
        (fun (m : T.Method_ref.t) ->
          { Method_ref.owner = m.owner; name = m.name })
        (Layout.vtable layout c.name);
  }

module Symbols = struct
  let alloc = "lo_alloc"
  let cast_check = "lo_cast_check"
  let instanceof = "lo_instanceof"
  let string_concat = "lo_string_concat"
  let string_repeat = "lo_string_repeat"
  let string_compare = "lo_string_compare"
  let string_reverse = "lo_string_reverse"
  let empty_string = "LO_EMPTY_STRING"
  let start = "lo.start"

  let method_ (m : T.Method_ref.t) =
    Printf.sprintf "lo.user.%s.%s" m.owner m.name

  let constructor (c : T.Constructor_ref.t) =
    Printf.sprintf "lo.ctor.%s.%d" c.owner (List.length c.params)

  let class_descriptor name = "lo.class." ^ name

  let input_method = function
    | "read_int" -> "lo_read_int"
    | "read_bool" -> "lo_read_bool"
    | "read_string" -> "lo_read_string"
    | "eof" -> "lo_eof"
    | name -> invariant ("unknown Input method " ^ name)

  let output_method = function
    | "print_int" -> "lo_print_int"
    | "print_bool" -> "lo_print_bool"
    | "print_string" -> "lo_print_string"
    | "println" -> "lo_println"
    | name -> invariant ("unknown Output method " ^ name)

  let global : T.Binding.global -> symbol = function
    | In -> "lo.preamble.in"
    | Out -> "lo.preamble.out"
    | Err -> "lo.preamble.err"
end

let var_name (v : T.Var.t) = v.name

let primitive_binop : T.Expr.binop -> binop option = function
  | Iadd -> Some Iadd
  | Isub -> Some Isub
  | Imul -> Some Imul
  | Idiv -> Some Idiv
  | Imod -> Some Imod
  | Ilt -> Some Ilt
  | Igt -> Some Igt
  | Ieq -> Some Ieq
  | Req -> Some Req
  | Sconcat | Srepeat | Slt | Sgt | Seq | And | Or -> None

let string_comparison : T.Expr.binop -> binop = function
  | Slt -> Ilt
  | Sgt -> Igt
  | Seq -> Ieq
  | _ -> invariant "non-string comparison reached string lowering"

let emit_binary builder ty op lhs rhs =
  let dest = fresh_temp builder ty in
  emit builder (Binary { dest; op; lhs; rhs });
  Temp dest

let emit_unary builder ty op operand =
  let dest = fresh_temp builder ty in
  emit builder (Unary { dest; op; operand });
  Temp dest

let initialize_string_fields builder owner object_ =
  List.iter
    (fun (field : T.Field.t) ->
      if field.ty = TString then
        emit builder
          (Store
             {
               base = object_;
               offset = field_offset field.index;
               value = Global Symbols.empty_string;
             }))
    (Layout.fields builder.layout owner)

let rec lower_expr builder (e : T.Expr.t) =
  let open T.Expr in
  match e.desc with
  | Lit literal -> lower_literal literal
  | Var binding -> lower_binding builder binding
  | This -> Var "this"
  | Null -> Null
  | New (target, actuals) -> lower_new builder target actuals
  | MethodCall call -> (
      match lower_call builder call with
      | Some value -> value
      | None -> invariant "void call used as an expression")
  | Unary (op, operand) -> lower_unary builder op operand
  | Binary (op, lhs, rhs) -> lower_binary builder e op lhs rhs
  | Cond (condition, yes, no) -> lower_cond builder e.ty condition yes no
  | Cast (kind, operand) -> lower_cast builder e.ty kind operand
  | InstanceOf (operand, target) ->
      value_call builder TBool Symbols.instanceof
        [ lower_expr builder operand; Global (Symbols.class_descriptor target) ]

and lower_literal : Liveoak_frontend.Ast.lit -> operand = function
  | LInt n -> Int n
  | LBool b -> Bool b
  | LString "" -> Global Symbols.empty_string
  | LString bytes -> Str bytes

and lower_binding builder : T.Binding.t -> operand = function
  | Local v -> Var (var_name v)
  | Field f ->
      let dest = fresh_temp builder (lower_ty f.ty) in
      emit builder
        (Load { dest; base = Var "this"; offset = field_offset f.index });
      Temp dest
  | Global global -> Global (Symbols.global global)

and lower_new builder target actuals =
  let actuals = List.map (lower_expr builder) actuals in
  let object_ =
    value_call builder TPtr Symbols.alloc
      [ Global (Symbols.class_descriptor target.owner) ]
  in
  initialize_string_fields builder target.owner object_;
  void_call builder (Symbols.constructor target) (object_ :: actuals);
  object_

and lower_unary builder op operand =
  let operand = lower_expr builder operand in
  match op with
  | T.Expr.Ineg -> emit_unary builder TInt Ineg operand
  | Not -> emit_unary builder TBool Not operand
  | Srev -> value_call builder TPtr Symbols.string_reverse [ operand ]

and lower_binary builder expression op lhs rhs =
  match op with
  | T.Expr.And | Or -> lower_boolean_value builder expression
  | Sconcat | Srepeat ->
      let lhs = lower_expr builder lhs in
      let rhs = lower_expr builder rhs in
      let callee =
        match op with
        | Sconcat -> Symbols.string_concat
        | Srepeat -> Symbols.string_repeat
        | _ -> assert false
      in
      value_call builder TPtr callee [ lhs; rhs ]
  | Slt | Sgt | Seq ->
      let lhs = lower_expr builder lhs in
      let rhs = lower_expr builder rhs in
      let comparison =
        value_call builder TInt Symbols.string_compare [ lhs; rhs ]
      in
      emit_binary builder TBool (string_comparison op) comparison (Int 0l)
  | _ ->
      let lhs = lower_expr builder lhs in
      let rhs = lower_expr builder rhs in
      let op =
        match primitive_binop op with
        | Some op -> op
        | None -> invariant "non-primitive binary operator escaped lowering"
      in
      emit_binary builder (lower_ty expression.ty) op lhs rhs

and lower_cast builder ty kind operand =
  match kind with
  | T.Expr.Upcast -> lower_expr builder operand
  | Downcast ->
      let target =
        match ty with
        | TClass name -> name
        | _ -> invariant "downcast target is not a class"
      in
      value_call builder TPtr Symbols.cast_check
        [ lower_expr builder operand; Global (Symbols.class_descriptor target) ]

and lower_call builder
    ({ receiver; target; actuals; dispatch } as call : T.Expr.call) =
  match receiver.desc with
  | Var (Global global) -> lower_preamble_call builder global call
  | _ ->
      let receiver = lower_expr builder receiver in
      let actuals = List.map (lower_expr builder) actuals in
      lower_instance_call builder receiver target actuals dispatch

and lower_preamble_call builder global ({ target; actuals; _ } : T.Expr.call) =
  let actuals = List.map (lower_expr builder) actuals in
  let callee, args =
    match global with
    | In -> (Symbols.input_method target.name, actuals)
    | Out -> (Symbols.output_method target.name, actuals @ [ Int 0l ])
    | Err -> (Symbols.output_method target.name, actuals @ [ Int 1l ])
  in
  let dest =
    if target.ret = TVoid then None
    else Some (fresh_temp builder (lower_ty target.ret))
  in
  emit builder (Call { dest; callee; args });
  Option.map (fun temp -> Temp temp) dest

and lower_instance_call builder receiver target actuals dispatch =
  let args = receiver :: actuals in
  let dest =
    if target.ret = TVoid then None
    else Some (fresh_temp builder (lower_ty target.ret))
  in
  (match dispatch with
  | Direct ->
      emit builder (Call { dest; callee = Symbols.method_ target; args })
  | Virtual ->
      emit builder (Nullcheck { ptr = receiver; method_name = target.name });
      let descriptor = fresh_temp builder TAddr in
      emit builder (Load { dest = descriptor; base = receiver; offset = 0 });
      let vtable = fresh_temp builder TAddr in
      emit builder
        (Load
           {
             dest = vtable;
             base = Temp descriptor;
             offset = descriptor_vtable_offset;
           });
      let callee = fresh_temp builder TAddr in
      emit builder
        (Load
           {
             dest = callee;
             base = Temp vtable;
             offset = vtable_slot_offset (Layout.slot builder.layout target);
           });
      emit builder (Call_indirect { dest; callee = Temp callee; args }));
  Option.map (fun temp -> Temp temp) dest

and lower_boolean_value builder expression =
  let result = fresh_local builder TBool in
  let true_block = fresh_block builder "boolean true" in
  let false_block = fresh_block builder "boolean false" in
  let join_block = fresh_block builder "boolean join" in
  lower_condition builder expression true_block.label false_block.label;
  start_block builder true_block;
  emit builder (Copy { dest = result; src = Bool true });
  terminate builder (Br join_block.label);
  start_block builder false_block;
  emit builder (Copy { dest = result; src = Bool false });
  terminate builder (Br join_block.label);
  start_block builder join_block;
  Var result

and lower_condition builder (expression : T.Expr.t) if_true if_false =
  match expression.desc with
  | Lit (LBool value) ->
      terminate builder (Br (if value then if_true else if_false))
  | Binary (And, lhs, rhs) ->
      let rhs_block = fresh_block builder "and rhs" in
      lower_condition builder lhs rhs_block.label if_false;
      start_block builder rhs_block;
      lower_condition builder rhs if_true if_false
  | Binary (Or, lhs, rhs) ->
      let rhs_block = fresh_block builder "or rhs" in
      lower_condition builder lhs if_true rhs_block.label;
      start_block builder rhs_block;
      lower_condition builder rhs if_true if_false
  | _ ->
      let cond = lower_expr builder expression in
      terminate builder (Cbr { cond; if_true; if_false })

and lower_cond builder ty condition yes no =
  let result = fresh_local builder (lower_ty ty) in
  let yes_block = fresh_block builder "conditional true" in
  let no_block = fresh_block builder "conditional false" in
  let join_block = fresh_block builder "conditional join" in
  lower_condition builder condition yes_block.label no_block.label;
  start_block builder yes_block;
  emit builder (Copy { dest = result; src = lower_expr builder yes });
  terminate builder (Br join_block.label);
  start_block builder no_block;
  emit builder (Copy { dest = result; src = lower_expr builder no });
  terminate builder (Br join_block.label);
  start_block builder join_block;
  Var result

let is_pointer_ty : Liveoak_frontend.Ast.ty -> bool = function
  | TString | TClass _ | TNull -> true
  | TInt | TBool | TVoid -> false

let default_value : Liveoak_frontend.Ast.ty -> operand = function
  | TInt -> Int 0l
  | TBool -> Bool false
  | TString -> Global Symbols.empty_string
  | TClass _ | TNull -> Null
  | TVoid -> invariant "void variable"

let lower_local_initializers builder locals =
  List.iter
    (fun (v : T.Var.t) ->
      emit builder (Copy { dest = var_name v; src = default_value v.ty }))
    locals

let rec lower_stmt builder loop_exit (stmt : T.Stmt.t) =
  let open T.Stmt in
  match stmt.desc with
  | Assign (Local var, value) ->
      emit builder
        (Copy { dest = var_name var; src = lower_expr builder value })
  | Assign (Field field, value) ->
      let value = lower_expr builder value in
      if is_pointer_ty field.ty then
        emit builder
          (Gc_write_barrier
             { base = Var "this"; offset = field_offset field.index; value })
      else
        emit builder
          (Store { base = Var "this"; offset = field_offset field.index; value })
  | CallStmt call -> ignore (lower_call builder call)
  | If (condition, yes, no) -> lower_if builder loop_exit condition yes no
  | While (condition, body) -> lower_while builder condition body
  | Break -> (
      match loop_exit with
      | Some label -> terminate builder (Br label)
      | None -> invariant "break outside a loop")
  | Return value -> terminate builder (Ret (Some (lower_expr builder value)))
  | Skip -> ()

and lower_stmts builder loop_exit = function
  | [] -> ()
  | stmt :: rest ->
      if Option.is_some builder.current then lower_stmt builder loop_exit stmt;
      lower_stmts builder loop_exit rest

and lower_block builder loop_exit block =
  lower_stmts builder loop_exit (Liveoak_support.Nonempty.to_list block)

and lower_if builder loop_exit condition yes no =
  let yes_block = fresh_block builder "if true" in
  let no_block = fresh_block builder "if false" in
  let join_block = fresh_block builder "if join" in
  lower_condition builder condition yes_block.label no_block.label;
  start_block builder yes_block;
  lower_block builder loop_exit yes;
  let yes_falls_through = Option.is_some builder.current in
  if yes_falls_through then terminate builder (Br join_block.label);
  start_block builder no_block;
  lower_block builder loop_exit no;
  let no_falls_through = Option.is_some builder.current in
  if no_falls_through then terminate builder (Br join_block.label);
  if yes_falls_through || no_falls_through then start_block builder join_block

and lower_while builder condition body =
  let condition_block = fresh_block builder "while condition" in
  let body_block = fresh_block builder "while body" in
  let exit_block = fresh_block builder "while exit" in
  terminate builder (Br condition_block.label);
  start_block builder condition_block;
  lower_condition builder condition body_block.label exit_block.label;
  start_block builder body_block;
  lower_block builder (Some exit_block.label) body;
  if Option.is_some builder.current then
    terminate builder (Br condition_block.label);
  start_block builder exit_block

let vars vars = List.map (fun (v : T.Var.t) -> (var_name v, lower_ty v.ty)) vars

let finish_func builder ~name ~params ~locals ~ret =
  if Option.is_some builder.current then invariant "finalized an open block";
  {
    name;
    params;
    locals = locals @ List.rev builder.locals_rev;
    temps = List.rev builder.temps_rev;
    ret;
    blocks = List.rev builder.blocks_rev;
  }

let lower_method layout (method_ : T.Method.t) =
  match method_.body with
  | Intrinsic _ -> None
  | Source body ->
      let name = Symbols.method_ method_.target in
      let builder = make_builder layout name in
      lower_local_initializers builder method_.locals;
      lower_block builder None body;
      let ret = lower_ty method_.target.ret in
      if Option.is_some builder.current then
        if ret = TVoid then terminate builder (Ret None)
        else invariant "non-void method falls through";
      Some
        (finish_func builder ~name
           ~params:(("this", TPtr) :: vars method_.formals)
           ~locals:(vars method_.locals) ~ret)

let lower_constructor layout (constructor : T.Constructor.t) =
  let name = Symbols.constructor constructor.target in
  let builder = make_builder layout name in
  lower_local_initializers builder constructor.locals;
  Option.iter
    (fun (delegation : T.Constructor.delegation) ->
      let actuals = List.map (lower_expr builder) delegation.actuals in
      void_call builder
        (Symbols.constructor delegation.target)
        (Var "this" :: actuals))
    constructor.delegate;
  lower_stmts builder None constructor.body;
  if Option.is_some builder.current then terminate builder (Ret None);
  finish_func builder ~name
    ~params:(("this", TPtr) :: vars constructor.formals)
    ~locals:(vars constructor.locals) ~ret:TVoid

let lower_start layout =
  let constructor, method_ = Layout.entry layout in
  let builder = make_builder layout Symbols.start in
  let object_ =
    value_call builder TPtr Symbols.alloc
      [ Global (Symbols.class_descriptor constructor.owner) ]
  in
  initialize_string_fields builder constructor.owner object_;
  void_call builder (Symbols.constructor constructor) [ object_ ];
  let result = value_call builder TInt (Symbols.method_ method_) [ object_ ] in
  terminate builder (Ret (Some result));
  finish_func builder ~name:Symbols.start ~params:[] ~locals:[] ~ret:TInt

let lower (T.Program classes) layout : t =
  {
    classes = List.map (lower_class layout) classes;
    literals = Layout.literals layout;
    functions =
      List.concat_map
        (fun (class_ : T.Class.t) ->
          List.filter_map (lower_method layout) class_.methods
          @ List.map (lower_constructor layout) class_.constructors)
        classes
      @ [ lower_start layout ];
  }
