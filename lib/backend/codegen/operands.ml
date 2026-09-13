module T = Liveoak_sema.Typed_ast

type emitter = Frame.t -> T.Expr.t -> Wasm.Instr.t list
type t = Value of T.Expr.t | Parked of Frame.held

let rec may_collect (e : T.Expr.t) =
  match e.desc with
  | Lit (LString _) | New _ | MethodCall _ -> true
  | Unary (Srev, _) | Binary ((Sconcat | Srepeat | Slt | Sgt | Seq), _, _) ->
      true
  | Lit (LInt _ | LBool _) | Var _ | This | Null -> false
  | Unary ((Ineg | Not), x) -> may_collect x
  | Binary (_, l, r) -> may_collect l || may_collect r
  | Cond (c, a, b) -> may_collect c || may_collect a || may_collect b
  (* LO-4: the backend does not yet model the class hierarchy. *)
  | Cast _ -> invalid_arg "Operands.may_collect: LO-4 casts are not implemented"
  | InstanceOf _ ->
      invalid_arg "Operands.may_collect: LO-4 instanceof is not implemented"

let stage ?(always = false) ~expr frame operands =
  let pointer = function
    | Value (e : T.Expr.t) -> Abi_constants.is_pointer e.ty
    | Parked _ -> true
  in
  let collects = function Value e -> may_collect e | Parked _ -> false in
  let value = function
    | Value e -> expr frame e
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
