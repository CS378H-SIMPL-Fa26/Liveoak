(* Execution will be migrated separately from the LO-3 checking pipeline. *)
let run (_ : Liveoak_sema.Typed_ast.t) : (int32, Runtime_error.t) result =
  Error { message = "LO-3 interpretation is not implemented"; exit_code = 2 }

(*
open Liveoak_frontend
open Liveoak_sema

type flow = Normal | Return of Value.t | Break

module String_map = Map.Make (String)

type runtime = { methods : Typed_ast.method_decl String_map.t }
type frame = Value.t array

exception Runtime_abort of Runtime_error.t

let invariantf : ('a, Format.formatter, unit, 'b) format4 -> 'a =
 fun fmt ->
  Format.kasprintf
    (fun message -> failwith ("interpreter invariant violated: " ^ message))
    fmt

let default_value : Ast.ty -> Value.t = function
  | TInt -> Value.default_int
  | TBool -> Value.default_bool
  | TString -> Value.default_string
  | TClass name ->
      invariantf "class type '%s' reached the LO-2 interpreter" name
  | TVoid -> invariantf "void type has no default value"

let expect_value : ('a, string) result -> 'a = function
  | Ok value -> value
  | Error message -> invariantf "%s" message

let int_value value = expect_value (Value.expect_int value)
let bool_value value = expect_value (Value.expect_bool value)
let string_value value = expect_value (Value.expect_string value)

let get_var (fr : frame) (v : Typed_ast.var) : Value.t =
  match v.slot with
  | slot when slot >= 0 && slot < Array.length fr -> fr.(slot)
  | slot ->
      invariantf "slot %d for variable '%s' is outside a frame of size %d" slot
        v.name (Array.length fr)

let set_var (fr : frame) (v : Typed_ast.var) (value : Value.t) : unit =
  match v.slot with
  | slot when slot >= 0 && slot < Array.length fr -> fr.(slot) <- value
  | slot ->
      invariantf "slot %d for variable '%s' is outside a frame of size %d" slot
        v.name (Array.length fr)

let reverse_utf8 (s : string) : string =
  let rec codepoints_reversed pos acc =
    match pos with
    | pos when pos = String.length s -> acc
    | pos -> (
        let decoded = String.get_utf_8_uchar s pos in
        match Uchar.utf_decode_is_valid decoded with
        | false -> invariantf "a runtime String contains malformed UTF-8"
        | true ->
            codepoints_reversed
              (pos + Uchar.utf_decode_length decoded)
              (Uchar.utf_decode_uchar decoded :: acc))
  in
  let codepoints = codepoints_reversed 0 [] in
  let out = Buffer.create (String.length s) in
  List.iter (Buffer.add_utf_8_uchar out) codepoints;
  Buffer.contents out

let repeat_string (s : string) (count : int32) : string =
  (match Int32.compare count 0l with
  | ordering when ordering < 0 ->
      raise (Runtime_abort (Runtime_error.negative_string_repeat count))
  | _ -> ());
  let count = Int32.to_int count in
  (match String.length s with
  | 0 -> ()
  | length when count > Sys.max_string_length / length -> raise Out_of_memory
  | _ -> ());
  let out = Buffer.create (count * String.length s) in
  for _ = 1 to count do
    Buffer.add_string out s
  done;
  Buffer.contents out

let apply_unary (op : Typed_ast.unop) (operand : Value.t) : Value.t =
  match op with
  | Ineg -> Value.Int (Integer.neg (int_value operand))
  | Srev -> Value.String (reverse_utf8 (string_value operand))
  | Not -> Value.Bool (not (bool_value operand))

let apply_binary (op : Typed_ast.binop) (left : Value.t) (right : Value.t) :
    Value.t =
  match op with
  | Iadd -> Value.Int (Integer.add (int_value left) (int_value right))
  | Isub -> Value.Int (Integer.sub (int_value left) (int_value right))
  | Imul -> Value.Int (Integer.mul (int_value left) (int_value right))
  | Idiv -> Value.Int (Integer.div (int_value left) (int_value right))
  | Imod -> Value.Int (Integer.rem (int_value left) (int_value right))
  | Ilt -> Value.Bool (Int32.compare (int_value left) (int_value right) < 0)
  | Igt -> Value.Bool (Int32.compare (int_value left) (int_value right) > 0)
  | Ieq -> Value.Bool (int_value left = int_value right)
  | Sconcat -> Value.String (string_value left ^ string_value right)
  | Srepeat ->
      Value.String (repeat_string (string_value left) (int_value right))
  | Slt ->
      Value.Bool (String.compare (string_value left) (string_value right) < 0)
  | Sgt ->
      Value.Bool (String.compare (string_value left) (string_value right) > 0)
  | Seq -> Value.Bool (String.equal (string_value left) (string_value right))
  | Beq -> Value.Bool (bool_value left = bool_value right)
  | And | Or ->
      invariantf "short-circuit operator reached eager binary evaluation"

let lookup_method (rt : runtime) (name : string) : Typed_ast.method_decl =
  match String_map.find_opt name rt.methods with
  | Some meth -> meth
  | None -> invariantf "resolved method '%s' is absent from the program" name

let rec eval_expr (rt : runtime) (fr : frame) (e : Typed_ast.expr) : Value.t =
  match e.desc with
  | Lit (LInt n) -> Value.Int n
  | Lit (LBool b) -> Value.Bool b
  | Lit (LString s) -> Value.String s
  | Var v -> get_var fr v
  | Call (name, args) ->
      let values = eval_exprs rt fr args in
      call_method rt (lookup_method rt name) values
  | Unary (op, operand) -> apply_unary op (eval_expr rt fr operand)
  | Binary (And, left, right) -> (
      match bool_value (eval_expr rt fr left) with
      | true -> eval_expr rt fr right
      | false -> Value.Bool false)
  | Binary (Or, left, right) -> (
      match bool_value (eval_expr rt fr left) with
      | true -> Value.Bool true
      | false -> eval_expr rt fr right)
  | Binary (op, left, right) ->
      let left = eval_expr rt fr left in
      let right = eval_expr rt fr right in
      apply_binary op left right
  | Cond (condition, yes, no) -> (
      match bool_value (eval_expr rt fr condition) with
      | true -> eval_expr rt fr yes
      | false -> eval_expr rt fr no)

and eval_exprs (rt : runtime) (fr : frame) (args : Typed_ast.expr list) :
    Value.t list =
  match args with
  | [] -> []
  | arg :: rest ->
      let value = eval_expr rt fr arg in
      let values = eval_exprs rt fr rest in
      value :: values

and exec_stmt (rt : runtime) (fr : frame) (s : Typed_ast.stmt) : flow =
  match s.desc with
  | Assign (var, expr) ->
      let value = eval_expr rt fr expr in
      set_var fr var value;
      Normal
  | If (condition, yes, no) -> (
      match bool_value (eval_expr rt fr condition) with
      | true -> exec_block rt fr yes
      | false -> exec_block rt fr no)
  | While (condition, body) ->
      let rec loop () =
        match bool_value (eval_expr rt fr condition) with
        | false -> Normal
        | true -> (
            match exec_block rt fr body with
            | Normal -> loop ()
            | Break -> Normal
            | Return value -> Return value)
      in
      loop ()
  | Break -> Break
  | Return expr -> Return (eval_expr rt fr expr)
  | Skip -> Normal

and exec_block (rt : runtime) (fr : frame) (block : Typed_ast.block) : flow =
  let rec exec = function
    | [] -> Normal
    | stmt :: rest -> (
        match exec_stmt rt fr stmt with
        | Normal -> exec rest
        | (Return _ | Break) as abrupt -> abrupt)
  in
  exec (Liveoak_support.Nonempty.to_list block)

and call_method (rt : runtime) (meth : Typed_ast.method_decl)
    (actuals : Value.t list) : Value.t =
  let actual_count = List.length actuals in
  let formal_count = List.length meth.formals in
  (match actual_count = formal_count with
  | true -> ()
  | false ->
      invariantf "method '%s' received %d values for %d formals" meth.mname
        actual_count formal_count);
  let frame_size = List.length meth.formals + List.length meth.locals in
  let fr = Array.make frame_size Value.default_int in
  List.iter (fun var -> set_var fr var (default_value var.vty)) meth.locals;
  List.iter2 (set_var fr) meth.formals actuals;
  match exec_block rt fr meth.body with
  | Return value -> value
  | Normal ->
      invariantf "non-void method '%s' reached the end without returning"
        meth.mname
  | Break ->
      invariantf "method '%s' leaked a break past its enclosing loop" meth.mname

let build_runtime (methods : Typed_ast.method_decl list) : runtime =
  let methods =
    List.fold_left
      (fun table (meth : Typed_ast.method_decl) ->
        match String_map.find_opt meth.mname table with
        | Some _ ->
            invariantf "duplicate method '%s' reached interpretation" meth.mname
        | None -> String_map.add meth.mname meth table)
      String_map.empty methods
  in
  { methods }

let run_program (Typed_ast.Program methods : Typed_ast.t) : int32 =
  let rt = build_runtime methods in
  let main = lookup_method rt "main" in
  match call_method rt main [] with
  | Value.Int result -> result
  | Value.Bool _ | Value.String _ -> invariantf "main returned a non-int value"

let run (program : Typed_ast.t) : (int32, Runtime_error.t) result =
  try Ok (run_program program) with
  | Runtime_abort error -> Error error
  | Out_of_memory -> Error Runtime_error.out_of_memory *)
