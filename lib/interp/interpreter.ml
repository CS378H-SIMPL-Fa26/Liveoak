open Liveoak_frontend
open Liveoak_sema
module Layout = Liveoak_ir.Layout
module Dast = Liveoak_ir.Dast

type flow = Normal | Return of Value.t | Break
type frame = { this : Value.object_; slots : Value.t array }

exception Runtime_abort of Runtime_error.t

type _ Effect.t += Yield : Value.t -> Value.t Effect.t

let invariantf fmt =
  Format.kasprintf
    (fun message -> failwith ("interpreter invariant violated: " ^ message))
    fmt

let expect_value = function
  | Ok v -> v
  | Error message -> invariantf "%s" message

let int_value v = expect_value (Value.expect_int v)
let bool_value v = expect_value (Value.expect_bool v)
let string_value v = expect_value (Value.expect_string v)

let default_value : Ty.t -> Value.t = function
  | Ty.Int -> Value.default_int
  | Ty.Bool -> Value.default_bool
  | Ty.String -> Value.default_string
  | Ty.Class _ | Ty.Null | Ty.Gen _ -> Value.Null
  | Ty.Void -> invariantf "void type has no default value"

(* A deep handler captures the evaluator's loop/block continuation at yield.
   Each next/send consumes its one-shot continuation exactly once. Nested
   generators install their own handler, so their yields return to their caller. *)
let make_generator ~input ~output body =
  let generator : Value.generator =
    {
      state = Done;
      input_default = Option.fold ~none:Value.Null ~some:default_value input;
      output_default = default_value output;
    }
  in
  let start () =
    Effect.Deep.match_with body ()
      {
        retc =
          (fun flow ->
            generator.state <- Done;
            match flow with
            | Normal -> generator.output_default
            | Return _ | Break -> invariantf "abrupt flow escaped a generator");
        exnc =
          (fun exn ->
            generator.state <- Done;
            raise exn);
        effc =
          (fun (type a) (eff : a Effect.t) ->
            match eff with
            | Yield value ->
                Some
                  (fun (k : (a, Value.t) Effect.Deep.continuation) ->
                    generator.state <-
                      Suspended (fun sent -> Effect.Deep.continue k sent);
                    value)
            | _ -> None);
      }
  in
  generator.state <- Fresh start;
  Value.Generator generator

let resume_generator (g : Value.generator) sent =
  let resume =
    match (g.state, sent) with
    | Done, _ -> raise (Runtime_abort Runtime_error.generator_exhausted)
    | Running, _ -> raise (Runtime_abort Runtime_error.generator_running)
    | Fresh _, Some _ ->
        raise (Runtime_abort Runtime_error.generator_fresh_send)
    | Fresh start, None -> start
    | Suspended resume, sent ->
        let value = Option.value sent ~default:g.input_default in
        fun () -> resume value
  in
  g.state <- Running;
  try resume ()
  with exn ->
    g.state <- Done;
    raise exn

let generator_call g name actuals =
  match (name, actuals) with
  | "done", [] ->
      Value.Bool (match g.Value.state with Done -> true | _ -> false)
  | "next", [] -> resume_generator g None
  | "send", [ value ] -> resume_generator g (Some value)
  | _ -> invariantf "invalid generator protocol call"

let get_binding fr : Dast.Binding.t -> Value.t = function
  | Local v -> fr.slots.(v.slot)
  | Field f -> fr.this.fields.(f.index)
  | Global In -> Input
  | Global Out -> Output Stdout
  | Global Err -> Output Stderr

let set_target fr target value =
  match target with
  | Dast.Target.Local v -> fr.slots.(v.slot) <- value
  | Field f -> fr.this.fields.(f.index) <- value

let reverse_utf8 s =
  let rec collect pos acc =
    if pos = String.length s then acc
    else
      let u = String.get_utf_8_uchar s pos in
      if not (Uchar.utf_decode_is_valid u) then
        invariantf "a runtime String contains malformed UTF-8";
      collect (pos + Uchar.utf_decode_length u) (Uchar.utf_decode_uchar u :: acc)
  in
  let out = Buffer.create (String.length s) in
  List.iter (Buffer.add_utf_8_uchar out) (collect 0 []);
  Buffer.contents out

let repeat_string s count =
  if Int32.compare count 0l < 0 then
    raise (Runtime_abort (Runtime_error.negative_string_repeat count));
  let count = Int32.to_int count in
  if String.length s <> 0 && count > Sys.max_string_length / String.length s
  then raise Out_of_memory;
  let out = Buffer.create (count * String.length s) in
  for _ = 1 to count do
    Buffer.add_string out s
  done;
  Buffer.contents out

let apply_unary op operand =
  match op with
  | Dast.Expr.Ineg -> Value.Int (Integer.neg (int_value operand))
  | Not -> Bool (not (bool_value operand))

let apply_binary op left right =
  let open Dast.Expr in
  match op with
  | Iadd -> Value.Int (Integer.add (int_value left) (int_value right))
  | Isub -> Int (Integer.sub (int_value left) (int_value right))
  | Imul -> Int (Integer.mul (int_value left) (int_value right))
  | Idiv -> Int (Integer.div (int_value left) (int_value right))
  | Imod -> Int (Integer.rem (int_value left) (int_value right))
  | Ilt -> Bool (Int32.compare (int_value left) (int_value right) < 0)
  | Igt -> Bool (Int32.compare (int_value left) (int_value right) > 0)
  | Ieq -> Bool (int_value left = int_value right)
  | Req -> (
      match (left, right) with
      | Null, Null -> Bool true
      | Object left, Object right -> Bool (left == right)
      | Generator left, Generator right -> Bool (left == right)
      | Input, Input -> Bool true
      | Output left, Output right -> Bool (left = right)
      | ( (Null | Object _ | Generator _ | Input | Output _),
          (Null | Object _ | Generator _ | Input | Output _) ) ->
          Bool false
      | _ -> invariantf "non-reference operands reached reference equality")

(* The runtime class of a reference, or [None] for null. *)
let runtime_class : Value.t -> string option = function
  | Null -> None
  | Object obj -> Some obj.class_name
  | Input -> Some "Input"
  | Output _ -> Some "Output"
  | _ -> invariantf "a non-reference operand reached a class test"

let apply_prim rt (prim : Dast.Expr.prim) operands =
  match (prim, operands) with
  | String_concat, [ left; right ] ->
      Value.String (string_value left ^ string_value right)
  | String_repeat, [ left; right ] ->
      String (repeat_string (string_value left) (int_value right))
  | String_compare, [ left; right ] ->
      Int
        (Int32.of_int (String.compare (string_value left) (string_value right)))
  | String_reverse, [ operand ] -> String (reverse_utf8 (string_value operand))
  | Cast_check target, [ operand ] -> (
      match runtime_class operand with
      | Some runtime_class
        when not (Layout.subtype rt ~sub:runtime_class ~super:target) ->
          raise
            (Runtime_abort
               (Runtime_error.cast_failure ~runtime_class ~target_class:target))
      | _ -> operand)
  | Instance_of target, [ operand ] -> (
      match runtime_class operand with
      | Some runtime_class ->
          Bool (Layout.subtype rt ~sub:runtime_class ~super:target)
      | None -> Bool false)
  | _ -> invariantf "a runtime primitive with the wrong number of operands"

(* stdin as a byte stream with one byte of lookahead, mirroring the native
   runtime: [eof] peeks without consuming, token reads skip leading whitespace,
   and line reads consume the terminating newline. *)
let lookahead : char option ref = ref None

let peek_byte () =
  match !lookahead with
  | Some _ as c -> c
  | None ->
      let c = In_channel.input_char In_channel.stdin in
      lookahead := c;
      c

let next_byte () =
  let c = peek_byte () in
  lookahead := None;
  c

let is_whitespace = function
  | ' ' | '\t' | '\n' | '\r' | '\012' -> true
  | _ -> false

let rec skip_whitespace () =
  match peek_byte () with
  | Some c when is_whitespace c ->
      ignore (next_byte ());
      skip_whitespace ()
  | _ -> ()

(* The next whitespace-delimited token, or [None] at end of input. *)
let next_token () =
  skip_whitespace ();
  match peek_byte () with
  | None -> None
  | Some _ ->
      let b = Buffer.create 16 in
      let rec take () =
        match peek_byte () with
        | Some c when not (is_whitespace c) ->
            Buffer.add_char b c;
            ignore (next_byte ());
            take ()
        | _ -> ()
      in
      take ();
      Some (Buffer.contents b)

(* Bytes up to the next newline; the newline is consumed and excluded. *)
let read_line () =
  let b = Buffer.create 64 in
  let rec go () =
    match next_byte () with
    | None | Some '\n' -> ()
    | Some c ->
        Buffer.add_char b c;
        go ()
  in
  go ();
  Buffer.contents b

let input_eof () = Option.is_none (peek_byte ())

(* An optional sign followed by one or more decimal digits. *)
let is_decimal_int_token token =
  let length = String.length token in
  let first_digit =
    if length > 0 && (token.[0] = '-' || token.[0] = '+') then 1 else 0
  in
  if first_digit = length then false
  else
    let rec digits index =
      index = length
      ||
      match token.[index] with
      | '0' .. '9' -> digits (index + 1)
      | _ -> false
    in
    digits first_digit

(* A fresh object: every effective field at its type's default. *)
let allocate rt class_name =
  {
    Value.class_name;
    fields =
      Array.of_list
        (List.map
           (fun (f : Dast.Field.t) -> default_value f.ty)
           (Layout.fields rt class_name));
  }

let rec eval_expr rt fr (e : Dast.Expr.t) =
  let open Dast.Expr in
  match e.desc with
  | Lit (LInt n) -> Value.Int n
  | Lit (LBool b) -> Bool b
  | Lit (LString s) -> String s
  | Var binding -> get_binding fr binding
  | This -> Object fr.this
  | Null -> Null
  | New (target, args) ->
      let actuals = eval_exprs rt fr args in
      let obj = allocate rt target.owner in
      call_constructor rt obj target actuals;
      Object obj
  | MethodCall call_expr -> invoke rt fr call_expr
  | Unary (op, operand) -> apply_unary op (eval_expr rt fr operand)
  | Binary (op, left, right) ->
      let left = eval_expr rt fr left in
      apply_binary op left (eval_expr rt fr right)
  | Cond (condition, yes, no) ->
      if bool_value (eval_expr rt fr condition) then eval_expr rt fr yes
      else eval_expr rt fr no
  | Prim (prim, operands) -> apply_prim rt prim (eval_exprs rt fr operands)

(* Left to right; [::] would let OCaml evaluate the tail first. *)
and eval_exprs rt fr = function
  | [] -> []
  | expr :: rest ->
      let value = eval_expr rt fr expr in
      value :: eval_exprs rt fr rest

and invoke rt fr (call : Dast.Expr.call) =
  let receiver = eval_expr rt fr call.receiver in
  let actuals = eval_exprs rt fr call.actuals in
  (match receiver with
  | Null -> raise (Runtime_abort (Runtime_error.null_receiver call.target.name))
  | _ -> ());
  match receiver with
  | Generator generator -> generator_call generator call.target.name actuals
  | _ ->
      let meth =
        match (call.dispatch, receiver) with
        | Virtual, Object obj ->
            Layout.method_body rt
              (Layout.dispatch rt ~runtime_class:obj.class_name
                 ~name:call.target.name)
        | Virtual, (Input | Output _) | Direct, _ ->
            Layout.method_body rt call.target
        | Virtual, _ -> invariantf "virtual receiver is not an object"
      in
      call_method rt receiver meth actuals

and make_frame this formals locals actuals =
  if List.length formals <> List.length actuals then invariantf "arity mismatch";
  let slots =
    Array.make (List.length formals + List.length locals) Value.default_int
  in
  let fr = { this; slots } in
  List.iter
    (fun (v : Dast.Var.t) -> fr.slots.(v.slot) <- default_value v.ty)
    locals;
  List.iter2
    (fun (v : Dast.Var.t) value -> fr.slots.(v.slot) <- value)
    formals actuals;
  fr

and call_method rt receiver (meth : Dast.Method.t) actuals =
  match meth.body with
  | Intrinsic intrinsic -> call_intrinsic receiver intrinsic actuals
  | Source body -> (
      let this = expect_value (Value.expect_object receiver) in
      let fr = make_frame this meth.formals meth.locals actuals in
      match meth.target.ret with
      | Ty.Gen { input; output } ->
          make_generator ~input ~output (fun () -> exec_block rt fr body)
      | _ -> (
          match exec_block rt fr body with
          | Return value -> value
          | Normal when Ty.equal meth.target.ret Void -> Value.Null
          | Normal ->
              invariantf "non-void method '%s' fell through" meth.target.name
          | Break -> invariantf "method '%s' leaked break" meth.target.name))

and call_intrinsic receiver intrinsic actuals =
  let open Dast.Method in
  match (intrinsic, receiver, actuals) with
  | Read_int, Input, [] -> (
      match next_token () with
      | None -> raise (Runtime_abort Runtime_error.read_int_eof)
      | Some s when is_decimal_int_token s -> (
          match Int32.of_string_opt s with
          | Some n -> Value.Int n
          | None -> raise (Runtime_abort Runtime_error.read_int_malformed))
      | Some _ -> raise (Runtime_abort Runtime_error.read_int_malformed))
  | Read_bool, Input, [] -> (
      match next_token () with
      | Some "true" -> Bool true
      | Some "false" -> Bool false
      | Some _ | None -> raise (Runtime_abort Runtime_error.read_bool_invalid))
  | Read_string, Input, [] -> String (read_line ())
  | Eof, Input, [] -> Bool (input_eof ())
  | Print_int, Output channel, [ value ] ->
      output channel (Int32.to_string (int_value value));
      Value.Null
  | Print_bool, Output channel, [ value ] ->
      output channel (string_of_bool (bool_value value));
      Value.Null
  | Print_string, Output channel, [ value ] ->
      output channel (string_value value);
      Value.Null
  | Println, Output channel, [] ->
      output channel "\n";
      Value.Null
  | _ -> invariantf "invalid intrinsic invocation"

and output channel text =
  let oc =
    match channel with
    | Value.Stdout -> Out_channel.stdout
    | Stderr -> Out_channel.stderr
  in
  Out_channel.output_string oc text;
  Out_channel.flush oc

and exec_stmt rt fr (s : Dast.Stmt.t) =
  let open Dast.Stmt in
  match s.desc with
  | Assign (target, expr) ->
      set_target fr target (eval_expr rt fr expr);
      Normal
  | CallStmt call_expr ->
      ignore (invoke rt fr call_expr);
      Normal
  | If (condition, yes, no) ->
      if bool_value (eval_expr rt fr condition) then exec_block rt fr yes
      else exec_block rt fr no
  | While (condition, body) ->
      let rec loop () =
        if not (bool_value (eval_expr rt fr condition)) then Normal
        else
          match exec_block rt fr body with
          | Normal -> loop ()
          | Break -> Normal
          | Return _ as flow -> flow
      in
      loop ()
  | Break -> Break
  | Yield expr ->
      ignore (Effect.perform (Yield (eval_expr rt fr expr)));
      Normal
  | Receive (target, expr) ->
      let sent = Effect.perform (Yield (eval_expr rt fr expr)) in
      set_target fr target sent;
      Normal
  | Return expr -> Return (eval_expr rt fr expr)
  | Skip -> Normal

and exec_block rt fr block =
  let rec go = function
    | [] -> Normal
    | stmt :: rest -> (
        match exec_stmt rt fr stmt with
        | Normal -> go rest
        | (Break | Return _) as flow -> flow)
  in
  go (Liveoak_support.Nonempty.to_list block)

and call_constructor rt obj target actuals =
  let ctor = Layout.constructor_body rt target in
  let fr = make_frame obj ctor.formals ctor.locals actuals in
  Option.iter
    (fun (d : Dast.Constructor.delegation) ->
      call_constructor rt obj d.target (eval_exprs rt fr d.actuals))
    ctor.delegate;
  List.iter
    (fun stmt ->
      match exec_stmt rt fr stmt with
      | Normal -> ()
      | Break | Return _ -> invariantf "abrupt constructor flow")
    ctor.body

(* The layout is the whole runtime: every body is reached through it. *)
let run_program (rt : Layout.t) =
  let constructor, main = Layout.entry rt in
  let main_obj = allocate rt constructor.owner in
  call_constructor rt main_obj constructor [];
  int_value
    (call_method rt (Value.Object main_obj) (Layout.method_body rt main) [])

let run layout =
  lookahead := None;
  try Ok (run_program layout) with
  | Runtime_abort error -> Error error
  | Out_of_memory -> Error Runtime_error.out_of_memory
