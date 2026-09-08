open Liveoak_frontend
open Liveoak_sema

type runtime_error = { message : string; exit_code : int }
type value = VInt of int32 | VBool of bool | VString of string
type flow = Normal | Return of value | Break

module String_map = Map.Make (String)

type runtime = { methods : Typed_ast.method_decl String_map.t }
type frame = value array

exception Runtime_abort of runtime_error

let invariantf : ('a, Format.formatter, unit, 'b) format4 -> 'a =
 fun fmt ->
  Format.kasprintf
    (fun message -> failwith ("interpreter invariant violated: " ^ message))
    fmt

let default_value : Ast.ty -> value = function
  | TInt -> VInt 0l
  | TBool -> VBool false
  | TString -> VString ""

let int_value : value -> int32 = function
  | VInt n -> n
  | VBool _ | VString _ -> invariantf "expected an int value"

let bool_value : value -> bool = function
  | VBool b -> b
  | VInt _ | VString _ -> invariantf "expected a bool value"

let string_value : value -> string = function
  | VString s -> s
  | VInt _ | VBool _ -> invariantf "expected a String value"

let get_var (fr : frame) (v : Typed_ast.var) : value =
  if v.slot < 0 || v.slot >= Array.length fr then
    invariantf "slot %d for variable '%s' is outside a frame of size %d" v.slot
      v.name (Array.length fr);
  fr.(v.slot)

let set_var (fr : frame) (v : Typed_ast.var) (value : value) : unit =
  if v.slot < 0 || v.slot >= Array.length fr then
    invariantf "slot %d for variable '%s' is outside a frame of size %d" v.slot
      v.name (Array.length fr);
  fr.(v.slot) <- value

let reverse_utf8 (s : string) : string =
  let rec codepoints_reversed pos acc =
    if pos = String.length s then acc
    else
      let decoded = String.get_utf_8_uchar s pos in
      if not (Uchar.utf_decode_is_valid decoded) then
        invariantf "a runtime String contains malformed UTF-8";
      codepoints_reversed
        (pos + Uchar.utf_decode_length decoded)
        (Uchar.utf_decode_uchar decoded :: acc)
  in
  let codepoints = codepoints_reversed 0 [] in
  let out = Buffer.create (String.length s) in
  List.iter (Buffer.add_utf_8_uchar out) codepoints;
  Buffer.contents out

let repeat_string (s : string) (count : int32) : string =
  if Int32.compare count 0l < 0 then
    raise
      (Runtime_abort
         {
           message = Printf.sprintf "lo_string_repeat: negative count %ld" count;
           exit_code = 120;
         });
  let count = Int32.to_int count in
  if String.length s <> 0 && count > Sys.max_string_length / String.length s
  then raise Out_of_memory;
  let out = Buffer.create (count * String.length s) in
  for _ = 1 to count do
    Buffer.add_string out s
  done;
  Buffer.contents out

let int_div (left : int32) (right : int32) : int32 =
  if right = 0l then -1l
  else if left = Int32.min_int && right = -1l then Int32.min_int
  else Int32.div left right

let int_rem (left : int32) (right : int32) : int32 =
  if right = 0l then left
  else if left = Int32.min_int && right = -1l then 0l
  else Int32.rem left right

let apply_unary (op : Typed_ast.unop) (operand : value) : value =
  match op with
  | Ineg -> VInt (Int32.neg (int_value operand))
  | Srev -> VString (reverse_utf8 (string_value operand))
  | Not -> VBool (not (bool_value operand))

let apply_binary (op : Typed_ast.binop) (left : value) (right : value) : value =
  match op with
  | Iadd -> VInt (Int32.add (int_value left) (int_value right))
  | Isub -> VInt (Int32.sub (int_value left) (int_value right))
  | Imul -> VInt (Int32.mul (int_value left) (int_value right))
  | Idiv -> VInt (int_div (int_value left) (int_value right))
  | Imod -> VInt (int_rem (int_value left) (int_value right))
  | Ilt -> VBool (Int32.compare (int_value left) (int_value right) < 0)
  | Igt -> VBool (Int32.compare (int_value left) (int_value right) > 0)
  | Ieq -> VBool (int_value left = int_value right)
  | Sconcat -> VString (string_value left ^ string_value right)
  | Srepeat -> VString (repeat_string (string_value left) (int_value right))
  | Slt -> VBool (String.compare (string_value left) (string_value right) < 0)
  | Sgt -> VBool (String.compare (string_value left) (string_value right) > 0)
  | Seq -> VBool (String.equal (string_value left) (string_value right))
  | Beq -> VBool (bool_value left = bool_value right)
  | And | Or ->
      invariantf "short-circuit operator reached eager binary evaluation"

let lookup_method (rt : runtime) (name : string) : Typed_ast.method_decl =
  match String_map.find_opt name rt.methods with
  | Some meth -> meth
  | None -> invariantf "resolved method '%s' is absent from the program" name

let rec eval_expr (rt : runtime) (fr : frame) (e : Typed_ast.expr) : value =
  match e.desc with
  | Lit (LInt n) -> VInt n
  | Lit (LBool b) -> VBool b
  | Lit (LString s) -> VString s
  | Var v -> get_var fr v
  | Call (name, args) ->
      let values = eval_exprs rt fr args in
      call_method rt (lookup_method rt name) values
  | Unary (op, operand) -> apply_unary op (eval_expr rt fr operand)
  | Binary (And, left, right) ->
      if bool_value (eval_expr rt fr left) then eval_expr rt fr right
      else VBool false
  | Binary (Or, left, right) ->
      if bool_value (eval_expr rt fr left) then VBool true
      else eval_expr rt fr right
  | Binary (op, left, right) ->
      let left = eval_expr rt fr left in
      let right = eval_expr rt fr right in
      apply_binary op left right
  | Cond (condition, yes, no) ->
      if bool_value (eval_expr rt fr condition) then eval_expr rt fr yes
      else eval_expr rt fr no

and eval_exprs (rt : runtime) (fr : frame) (args : Typed_ast.expr list) :
    value list =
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
          | Return value -> Return value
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
    (actuals : value list) : value =
  if List.length actuals <> List.length meth.formals then
    invariantf "method '%s' received %d values for %d formals" meth.mname
      (List.length actuals) (List.length meth.formals);
  let frame_size = List.length meth.formals + List.length meth.locals in
  let fr = Array.make frame_size (VInt 0l) in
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
        if String_map.mem meth.mname table then
          invariantf "duplicate method '%s' reached interpretation" meth.mname;
        String_map.add meth.mname meth table)
      String_map.empty methods
  in
  { methods }

let run_program (Typed_ast.Program methods : Typed_ast.t) : int32 =
  let rt = build_runtime methods in
  let main = lookup_method rt "main" in
  match call_method rt main [] with
  | VInt result -> result
  | VBool _ | VString _ -> invariantf "main returned a non-int value"

let run (program : Typed_ast.t) : (int32, runtime_error) result =
  try Ok (run_program program) with
  | Runtime_abort error -> Error error
  | Out_of_memory ->
      Error { message = "lo_alloc: out of memory"; exit_code = 137 }
