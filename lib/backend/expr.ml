open Liveoak_wasm
module T = Liveoak_sema.Typed_ast

(* Every runtime entry point is a safepoint, and every method may reach one. *)
let rec may_collect (e : T.Expr.t) =
  match e.desc with
  | Lit (LString _) | New _ | MethodCall _ -> true
  | Unary (Srev, _) | Binary ((Sconcat | Srepeat | Slt | Sgt | Seq), _, _) ->
      true
  | Lit (LInt _ | LBool _) | Var _ | This | Null -> false
  | Unary ((Ineg | Not), x) -> may_collect x
  | Binary (_, l, r) -> may_collect l || may_collect r
  | Cond (c, a, b) -> may_collect c || may_collect a || may_collect b

type operand = Value of T.Expr.t | Parked of Frame.held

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
  | Lit (LString "") -> [ Address Abi.empty_string ]
  | Lit (LString s) ->
      Literals.push (Frame.literals frame) s @ [ Instr.Call "lo_string_new" ]
  | Var (Local v) -> Frame.read frame v
  | Var (Field f) ->
      Frame.this frame @ [ Instr.Load (Abi.field_offset f.index) ]
  | Var (Global g) -> [ Address (Abi.global_symbol g) ]
  | This -> Frame.this frame
  | Null -> [ Instr.int 0 ]
  | New (target, actuals) -> construct frame target actuals
  | MethodCall c -> dispatch frame c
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
          let stores, loads = stage frame [ Value l; Value r ] in
          stores @ loads @ binary op)
  | Cond (c, yes, no) ->
      emit frame c @ [ Instr.If (I32, emit frame yes, emit frame no) ]

and stage ?(always = false) frame operands =
  let pointer = function
    | Value (e : T.Expr.t) -> Abi.is_pointer e.ty
    | Parked _ -> true
  in
  let collects = function Value e -> may_collect e | Parked _ -> false in
  let value = function
    | Value e -> emit frame e
    | Parked h -> Frame.unpark frame h
  in
  let rec exposed = function
    | [] -> false
    | o :: rest -> (pointer o && List.exists collects rest) || exposed rest
  in
  if not (always || exposed operands) then ([], List.concat_map value operands)
  else
    let held =
      List.map (fun o -> (Frame.hold frame ~pointer:(pointer o), o)) operands
    in
    ( List.concat_map (fun (h, o) -> Frame.park frame h (value o)) held,
      List.concat_map (fun (h, _) -> Frame.unpark frame h) held )

(* Evaluate the actuals, allocate, default the String fields, run the
   constructor, and leave the object. *)
and construct frame (target : T.Constructor_ref.t) actuals =
  Frame.with_temps frame (fun () ->
      let stores, loads =
        stage ~always:true frame (List.map (fun e -> Value e) actuals)
      in
      let obj = Frame.hold frame ~pointer:true in
      let empty_string (f : T.Field.t) =
        Frame.unpark frame obj
        @ [ Instr.Address Abi.empty_string; Store (Abi.field_offset f.index) ]
      in
      stores
      @ Frame.park frame obj
          [ Instr.Address (Abi.class_symbol target.owner); Call "lo_alloc" ]
      @ List.concat_map empty_string
          (Classes.string_fields (Frame.classes frame) target.owner)
      @ Frame.unpark frame obj @ loads
      @ [
          Instr.Call
            (Abi.constructor_symbol ~owner:target.owner (List.length actuals));
        ]
      @ Frame.unpark frame obj)

and dispatch frame ({ receiver; target; actuals } : T.Expr.call) =
  Frame.with_temps frame (fun () ->
      let self = Frame.hold frame ~pointer:true in
      let receiver = Frame.park frame self (emit frame receiver) in
      let stores, loads =
        stage frame (Parked self :: List.map (fun e -> Value e) actuals)
      in
      let abort =
        Literals.push (Frame.literals frame) target.name
        @ [ Instr.Call "lo_abort_null_receiver"; Unreachable ]
      in
      receiver @ stores @ Frame.unpark frame self
      @ [ Instr.Eqz; If (Unit, abort, []) ]
      @ loads @ Frame.unpark frame self
      @ [
          Instr.Load 0;
          Load Abi.descriptor_vtable_offset;
          Load (4 * Classes.slot (Frame.classes frame) target);
          Call_indirect (Abi.signature_of target);
        ])
