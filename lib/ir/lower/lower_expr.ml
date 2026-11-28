open Liveoak_frontend
open Loir
open Operand
open Instr
open Terminator
open Loir_builder
open Core.Result.Let_syntax
module T = Dast

let rec lower builder (e : T.Expr.t) =
  let open T.Expr in
  match e.desc with
  | Lit literal -> Ok (builder, lower_literal literal)
  | Var binding -> lower_binding builder binding
  | This -> Ok (builder, Operand.Var "this")
  | Null -> Ok (builder, Null)
  | New (target, actuals) -> lower_new builder target actuals
  | MethodCall method_call -> (
      let%bind builder, value = call builder method_call in
      match value with
      | Some value -> Ok (builder, value)
      | None -> Error Lower_error.Void_call_in_expression)
  | Unary (op, operand) -> lower_unary builder op operand
  | Binary (op, lhs, rhs) -> lower_binary builder e op lhs rhs
  | Cond (condition, yes, no) -> lower_cond builder e condition yes no
  | Prim (prim, operands) ->
      let%bind builder, operands = lower_list builder operands in
      Runtime.primitive_call builder prim operands
  | Resume (generator, sent) -> lower_resume builder e generator sent
  | Is_done generator -> lower_is_done builder generator

and lower_list builder exprs =
  let%bind builder, operands_rev =
    Core.List.fold_result exprs ~init:(builder, [])
      ~f:(fun (builder, acc) expr ->
        let%bind builder, operand = lower builder expr in
        Ok (builder, operand :: acc))
  in
  Ok (builder, List.rev operands_rev)

and lower_literal : Ast.Expr.lit -> Operand.t = function
  | LInt n -> Int n
  | LBool b -> Bool b
  | LString "" -> Runtime.empty_string
  | LString bytes -> Str bytes

and lower_binding builder :
    T.Binding.t -> (Loir_builder.t * Operand.t, Lower_error.t) result = function
  | T.Binding.Local v -> Ok (builder, Var v.name)
  | T.Binding.Field f ->
      let builder, dest = fresh_temp builder (lower_ty f.ty) in
      let%bind builder =
        emit builder
          (Load { dest; base = Var "this"; offset = Offset.Field f.index })
      in
      Ok (builder, Temp dest)
  | T.Binding.Global global -> Ok (builder, Runtime.preamble_object global)

and lower_new builder target actuals =
  let%bind builder, actuals = lower_list builder actuals in
  let%bind builder, object_ =
    Runtime.Initialize.allocate builder target.owner
  in
  let%bind builder =
    emit builder
      (Call
         {
           dest = None;
           callee = Symbols.constructor target;
           args = object_ :: actuals;
         })
  in
  Ok (builder, object_)

and lower_unary builder op operand =
  let%bind builder, operand = lower builder operand in
  let op, ty =
    match op with T.Expr.Ineg -> (Instr.Ineg, TInt) | Not -> (Not, TBool)
  in
  let builder, dest = fresh_temp builder ty in
  let%bind builder = emit builder (Unary { dest; op; operand }) in
  Ok (builder, Temp dest)

and lower_binary builder expression op lhs rhs =
  let%bind builder, lhs = lower builder lhs in
  let%bind builder, rhs = lower builder rhs in
  let op : Instr.binop =
    match op with
    | T.Expr.Iadd -> Iadd
    | Isub -> Isub
    | Imul -> Imul
    | Idiv -> Idiv
    | Imod -> Imod
    | Ilt -> Ilt
    | Igt -> Igt
    | Ieq -> Ieq
    | Req -> Req
  in
  let builder, dest = fresh_temp builder (lower_ty expression.ty) in
  let%bind builder = emit builder (Binary { dest; op; lhs; rhs }) in
  Ok (builder, Temp dest)

(* A resume loads the address the generator carries and calls through it, so
   resuming needs no vtable. [send] must refuse a generator that has not
   started: it is suspended at no yield, so the value has nowhere to go. *)
and lower_resume builder expression generator sent =
  let%bind builder, object_ = lower builder generator in
  (* [next] sends the input type's default, which for a String is the empty
     string rather than zero; a plain generator ignores what it is sent. *)
  let%bind builder, input =
    match (sent, generator.ty) with
    | Some value, _ -> lower builder value
    | None, Ty.Gen { input = Some input; _ } ->
        Ok
          ( builder,
            Option.value (Runtime.Initialize.default_value input) ~default:Null
          )
    | None, _ -> Ok (builder, Int 0l)
  in
  (* Like a method call, the receiver is checked only once the argument has
     been evaluated, so the argument's effects happen even on a null one. *)
  let%bind builder =
    emit builder
      (Nullcheck
         {
           ptr = object_;
           method_name = (match sent with None -> "next" | Some _ -> "send");
         })
  in
  let%bind builder =
    match sent with
    | None -> Ok builder
    | Some _ ->
        let builder, state = fresh_temp builder TInt in
        let%bind builder =
          emit builder
            (Load
               { dest = state; base = object_; offset = Loir_generators.state })
        in
        let builder, unstarted = fresh_temp builder TBool in
        let%bind builder =
          emit builder
            (Binary
               {
                 dest = unstarted;
                 op = Ieq;
                 lhs = Temp state;
                 rhs = Int Loir_generators.State.fresh;
               })
        in
        let builder, refuse = fresh_block builder "refuse: unstarted" in
        let builder, started = fresh_block builder "started" in
        let%bind builder =
          terminate builder
            (Cbr
               {
                 cond = Temp unstarted;
                 if_true = refuse.label;
                 if_false = started.label;
               })
        in
        let%bind builder = start_block builder refuse in
        let%bind builder =
          terminate builder
            (Abort { callee = Runtime.abort_generator_unstarted; args = [] })
        in
        start_block builder started
  in
  let builder, address = fresh_temp builder TAddr in
  let%bind builder =
    emit builder
      (Load
         {
           dest = address;
           base = object_;
           offset = Loir_generators.resume_address;
         })
  in
  let builder, dest = fresh_temp builder (lower_ty expression.ty) in
  let%bind builder =
    emit builder
      (Call_indirect
         {
           dest = Some dest;
           callee = Temp address;
           args = [ object_; input ];
           dispatch = None;
         })
  in
  Ok (builder, Temp dest)

and lower_is_done builder generator =
  let%bind builder, object_ = lower builder generator in
  let%bind builder =
    emit builder (Nullcheck { ptr = object_; method_name = "done" })
  in
  let builder, state = fresh_temp builder TInt in
  let%bind builder =
    emit builder
      (Load { dest = state; base = object_; offset = Loir_generators.state })
  in
  let builder, dest = fresh_temp builder TBool in
  let%bind builder =
    emit builder
      (Binary
         {
           dest;
           op = Ieq;
           lhs = Temp state;
           rhs = Int Loir_generators.State.finished;
         })
  in
  Ok (builder, Temp dest)

and call builder ({ receiver; target; actuals; dispatch } : T.Expr.call) =
  let%bind builder, object_ = lower builder receiver in
  let%bind builder, actuals = lower_list builder actuals in
  let args = object_ :: actuals in
  let builder, dest =
    if Ty.equal target.ret Ty.Void then (builder, None)
    else
      let builder, temp = fresh_temp builder (lower_ty target.ret) in
      (builder, Some temp)
  in
  let%bind builder =
    match dispatch with
    | T.Expr.Direct ->
        emit builder (Call { dest; callee = Symbols.method_ target; args })
    | Virtual ->
        (* The receiver's static class bounds the implementations the slot can
           hold; a receiver typed null has no class, so the target's owner. *)
        let receiver_class =
          match receiver.ty with Ty.Class name -> name | _ -> target.owner
        in
        let%bind builder =
          emit builder (Nullcheck { ptr = object_; method_name = target.name })
        in
        let builder, descriptor = fresh_temp builder TAddr in
        let%bind builder =
          emit builder
            (Load
               { dest = descriptor; base = object_; offset = Offset.Descriptor })
        in
        let builder, vtable = fresh_temp builder TAddr in
        let%bind builder =
          emit builder
            (Load
               { dest = vtable; base = Temp descriptor; offset = Offset.Vtable })
        in
        let builder, callee = fresh_temp builder TAddr in
        let%bind builder =
          emit builder
            (Load
               {
                 dest = callee;
                 base = Temp vtable;
                 offset = Offset.Slot (Layout.slot (layout builder) target);
               })
        in
        emit builder
          (Call_indirect
             {
               dest;
               callee = Temp callee;
               args;
               dispatch =
                 Some
                   {
                     receiver_class;
                     method_owner = target.owner;
                     method_name = target.name;
                     slot = Layout.slot (layout builder) target;
                   };
             })
  in
  Ok (builder, Option.map (fun temp -> Temp temp) dest)

and lower_cond builder (e : T.Expr.t) condition yes no =
  (* A boolean conditional is a branch onto one of two constants, so however
     deeply [&], [|] and [!] nest in it, they all jump toward the one join. *)
  let condition, yes, no =
    if Ty.equal e.ty Ty.Bool then
      let literal b : T.Expr.t =
        { desc = Lit (LBool b); ty = Ty.Bool; loc = e.loc }
      in
      (e, literal true, literal false)
    else (condition, yes, no)
  in
  let builder, result = fresh_local builder (lower_ty e.ty) in
  let builder, if_true, if_false, join =
    fresh_blocks builder "conditional true" "conditional false"
      "conditional join"
  in
  let%bind builder =
    branch builder condition ~if_true:if_true.label ~if_false:if_false.label
  in
  (* Both arms assign [result] and fall through, so unlike [lower_if] there is
     no fall-through check and the join is always reached. *)
  let arm builder block expression =
    let%bind builder = start_block builder block in
    let%bind builder, value = lower builder expression in
    let%bind builder = emit builder (Copy { dest = result; src = value }) in
    terminate builder (Br join.label)
  in
  let%bind builder = arm builder if_true yes in
  let%bind builder = arm builder if_false no in
  let%bind builder = start_block builder join in
  Ok (builder, Operand.Var result)

(* Closes the open block with a jump to [if_true] or [if_false] on a boolean.
   [&] and [|] arrive as conditionals with a literal arm, so jumping through a
   conditional's arms rather than joining their values short-circuits with no
   result variable; a literal arm, like a literal condition, is a plain jump. *)
and branch builder (e : T.Expr.t) ~if_true ~if_false =
  match e.desc with
  | Lit (LBool b) -> terminate builder (Br (if b then if_true else if_false))
  | Unary (Not, operand) ->
      branch builder operand ~if_true:if_false ~if_false:if_true
  | Cond (condition, yes, no) ->
      (* Any other arm gets a block of its own to branch from. *)
      let arm builder hint (arm : T.Expr.t) =
        match arm.desc with
        | Lit (LBool b) -> (builder, (if b then if_true else if_false), None)
        | _ ->
            let builder, block = fresh_block builder hint in
            (builder, block.label, Some (block, arm))
      in
      let builder, yes_label, yes_arm = arm builder "branch true" yes in
      let builder, no_label, no_arm = arm builder "branch false" no in
      let%bind builder =
        branch builder condition ~if_true:yes_label ~if_false:no_label
      in
      let continue builder = function
        | None -> Ok builder
        | Some (block, arm) ->
            let%bind builder = start_block builder block in
            branch builder arm ~if_true ~if_false
      in
      let%bind builder = continue builder yes_arm in
      continue builder no_arm
  | _ ->
      (* Both targets can coincide through a literal arm, as in [(c() | true)];
         the condition still runs for its effects. *)
      let%bind builder, cond = lower builder e in
      terminate builder
        (if if_true = if_false then Br if_true
         else Cbr { cond; if_true; if_false })
