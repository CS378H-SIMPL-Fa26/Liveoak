open Liveoak_frontend
open Liveoak_sema
module String_map = Map.Make (String)

type flow = Normal | Return of Value.t | Break
type frame = { this : Value.object_; slots : Value.t array }

type runtime = {
  classes : Typed_ast.Class.t String_map.t;
  methods : Typed_ast.Method.t String_map.t;
  constructors : Typed_ast.Constructor.t String_map.t;
}

exception Runtime_abort of Runtime_error.t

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

let default_value : Ast.ty -> Value.t = function
  | TInt -> Value.default_int
  | TBool -> Value.default_bool
  | TString -> Value.default_string
  | TClass _ -> Value.Null
  | TVoid -> invariantf "void type has no default value"

let key owner name = owner ^ "\000" ^ name
let ctor_key owner arity = key owner (string_of_int arity)

let get_binding fr : Typed_ast.Binding.t -> Value.t = function
  | Local v -> fr.slots.(v.slot)
  | Field f -> fr.this.fields.(f.index)
  | Global In -> Input
  | Global Out -> Output Stdout
  | Global Err -> Output Stderr

let set_target fr target value =
  match target with
  | Typed_ast.Target.Local v -> fr.slots.(v.slot) <- value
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
  | Typed_ast.Expr.Ineg -> Value.Int (Integer.neg (int_value operand))
  | Srev -> String (reverse_utf8 (string_value operand))
  | Not -> Bool (not (bool_value operand))

let apply_binary op left right =
  let open Typed_ast.Expr in
  match op with
  | Iadd -> Value.Int (Integer.add (int_value left) (int_value right))
  | Isub -> Int (Integer.sub (int_value left) (int_value right))
  | Imul -> Int (Integer.mul (int_value left) (int_value right))
  | Idiv -> Int (Integer.div (int_value left) (int_value right))
  | Imod -> Int (Integer.rem (int_value left) (int_value right))
  | Ilt -> Bool (Int32.compare (int_value left) (int_value right) < 0)
  | Igt -> Bool (Int32.compare (int_value left) (int_value right) > 0)
  | Ieq -> Bool (int_value left = int_value right)
  | Sconcat -> String (string_value left ^ string_value right)
  | Srepeat -> String (repeat_string (string_value left) (int_value right))
  | Slt -> Bool (String.compare (string_value left) (string_value right) < 0)
  | Sgt -> Bool (String.compare (string_value left) (string_value right) > 0)
  | Seq -> Bool (String.equal (string_value left) (string_value right))
  | Req -> (
      match (left, right) with
      | Null, Null -> Bool true
      | Object left, Object right -> Bool (left == right)
      | Input, Input -> Bool true
      | Output left, Output right -> Bool (left = right)
      | ( (Null | Object _ | Input | Output _),
          (Null | Object _ | Input | Output _) ) ->
          Bool false
      | _ -> invariantf "non-reference operands reached reference equality")
  | And | Or -> invariantf "short-circuit operator reached eager evaluation"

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

let lookup table kind key =
  match String_map.find_opt key table with
  | Some value -> value
  | None -> invariantf "resolved %s '%s' is absent" kind key

let lookup_class rt name = lookup rt.classes "class" name

let rec is_subclass rt ~sub ~super =
  sub = super
  ||
  match (lookup_class rt sub).parent with
  | None -> false
  | Some parent -> is_subclass rt ~sub:parent ~super

let rec effective_fields rt class_name =
  let cls = lookup_class rt class_name in
  let inherited =
    match cls.parent with
    | None -> []
    | Some parent -> effective_fields rt parent
  in
  inherited @ cls.fields

let rec lookup_virtual_method rt class_name method_name =
  match String_map.find_opt (key class_name method_name) rt.methods with
  | Some meth -> meth
  | None -> (
      match (lookup_class rt class_name).parent with
      | Some parent -> lookup_virtual_method rt parent method_name
      | None ->
          invariantf "runtime class '%s' has no method '%s'" class_name
            method_name)

let rec eval_expr rt fr (e : Typed_ast.Expr.t) =
  let open Typed_ast.Expr in
  match e.desc with
  | Lit (LInt n) -> Value.Int n
  | Lit (LBool b) -> Bool b
  | Lit (LString s) -> String s
  | Var binding -> get_binding fr binding
  | This -> Object fr.this
  | Null -> Null
  | New (target, args) ->
      let actuals = eval_exprs rt fr args in
      let fields =
        Array.of_list
          (List.map
             (fun (f : Typed_ast.Field.t) -> default_value f.ty)
             (effective_fields rt target.owner))
      in
      let obj = { Value.class_name = target.owner; fields } in
      call_constructor rt obj target actuals;
      Object obj
  | MethodCall call_expr -> invoke rt fr call_expr
  | Unary (op, operand) -> apply_unary op (eval_expr rt fr operand)
  | Binary (And, left, right) ->
      if bool_value (eval_expr rt fr left) then eval_expr rt fr right
      else Bool false
  | Binary (Or, left, right) ->
      if bool_value (eval_expr rt fr left) then Bool true
      else eval_expr rt fr right
  | Binary (op, left, right) ->
      let left = eval_expr rt fr left in
      apply_binary op left (eval_expr rt fr right)
  | Cond (condition, yes, no) ->
      if bool_value (eval_expr rt fr condition) then eval_expr rt fr yes
      else eval_expr rt fr no
  | Cast (kind, operand) -> (
      let value = eval_expr rt fr operand in
      let target =
        match e.ty with
        | TClass name -> name
        | _ -> invariantf "cast expression has a non-class result type"
      in
      match (kind, value) with
      | Upcast, _ | Downcast, Null -> value
      | Downcast, Object obj
        when is_subclass rt ~sub:obj.class_name ~super:target ->
          value
      | Downcast, Object obj ->
          raise
            (Runtime_abort
               (Runtime_error.cast_failure ~runtime_class:obj.class_name
                  ~target_class:target))
      | Downcast, _ -> invariantf "downcast operand is not an object")
  | InstanceOf (operand, target) -> (
      match eval_expr rt fr operand with
      | Null -> Bool false
      | Object obj -> Bool (is_subclass rt ~sub:obj.class_name ~super:target)
      | Input -> Bool (is_subclass rt ~sub:"Input" ~super:target)
      | Output _ -> Bool (is_subclass rt ~sub:"Output" ~super:target)
      | _ -> invariantf "instanceof operand is not an object")

(* Left to right; [::] would let OCaml evaluate the tail first. *)
and eval_exprs rt fr = function
  | [] -> []
  | expr :: rest ->
      let value = eval_expr rt fr expr in
      value :: eval_exprs rt fr rest

and invoke rt fr (call : Typed_ast.Expr.call) =
  let receiver = eval_expr rt fr call.receiver in
  let actuals = eval_exprs rt fr call.actuals in
  (match receiver with
  | Null -> raise (Runtime_abort (Runtime_error.null_receiver call.target.name))
  | _ -> ());
  let meth =
    match (call.dispatch, receiver) with
    | Virtual, Object obj ->
        lookup_virtual_method rt obj.class_name call.target.name
    | Virtual, (Input | Output _) | Direct, _ ->
        lookup rt.methods "method" (key call.target.owner call.target.name)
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
    (fun (v : Typed_ast.Var.t) -> fr.slots.(v.slot) <- default_value v.ty)
    locals;
  List.iter2
    (fun (v : Typed_ast.Var.t) value -> fr.slots.(v.slot) <- value)
    formals actuals;
  fr

and call_method rt receiver (meth : Typed_ast.Method.t) actuals =
  match meth.body with
  | Intrinsic intrinsic -> call_intrinsic receiver intrinsic actuals
  | Source body -> (
      let this = expect_value (Value.expect_object receiver) in
      let fr = make_frame this meth.formals meth.locals actuals in
      match exec_block rt fr body with
      | Return value -> value
      | Normal when meth.target.ret = TVoid -> Value.Null
      | Normal ->
          invariantf "non-void method '%s' fell through" meth.target.name
      | Break -> invariantf "method '%s' leaked break" meth.target.name)

and call_intrinsic receiver intrinsic actuals =
  let open Typed_ast.Method in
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

and exec_stmt rt fr (s : Typed_ast.Stmt.t) =
  let open Typed_ast.Stmt in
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
  let ctor =
    lookup rt.constructors "constructor"
      (ctor_key target.owner (List.length target.params))
  in
  let fr = make_frame obj ctor.formals ctor.locals actuals in
  Option.iter
    (fun (d : Typed_ast.Constructor.delegation) ->
      call_constructor rt obj d.target (eval_exprs rt fr d.actuals))
    ctor.delegate;
  List.iter
    (fun stmt ->
      match exec_stmt rt fr stmt with
      | Normal -> ()
      | Break | Return _ -> invariantf "abrupt constructor flow")
    ctor.body

let build_runtime classes =
  let add_unique kind key value table =
    if String_map.mem key table then invariantf "duplicate %s '%s'" kind key;
    String_map.add key value table
  in
  List.fold_left
    (fun rt (cls : Typed_ast.Class.t) ->
      let classes = add_unique "class" cls.name cls rt.classes in
      let methods =
        List.fold_left
          (fun table (m : Typed_ast.Method.t) ->
            add_unique "method" (key m.target.owner m.target.name) m table)
          rt.methods cls.methods
      in
      let constructors =
        List.fold_left
          (fun table (c : Typed_ast.Constructor.t) ->
            add_unique "constructor"
              (ctor_key c.target.owner (List.length c.target.params))
              c table)
          rt.constructors cls.constructors
      in
      { classes; methods; constructors })
    {
      classes = String_map.empty;
      methods = String_map.empty;
      constructors = String_map.empty;
    }
    classes

let run_program (Typed_ast.Program classes) =
  let rt = build_runtime classes in
  let main_class = lookup rt.classes "class" "Main" in
  let main_obj =
    {
      Value.class_name = "Main";
      fields =
        Array.of_list
          (List.map
             (fun (f : Typed_ast.Field.t) -> default_value f.ty)
             (effective_fields rt main_class.name));
    }
  in
  let ctor = { Typed_ast.Constructor_ref.owner = "Main"; params = [] } in
  call_constructor rt main_obj ctor [];
  let meth = lookup rt.methods "method" (key "Main" "main") in
  int_value (call_method rt (Value.Object main_obj) meth [])

let run program =
  lookahead := None;
  try Ok (run_program program) with
  | Runtime_abort error -> Error error
  | Out_of_memory -> Error Runtime_error.out_of_memory
