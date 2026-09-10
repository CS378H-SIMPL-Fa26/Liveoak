open Liveoak_support
open Liveoak_frontend
open Liveoak_sema

let user_symbol name = "lo.user." ^ name
let instruction text = "  " ^ text ^ "\n"
let value_types count = String.concat ", " (List.init count (fun _ -> "i32"))

let signature name parameters results =
  Printf.sprintf ".functype %s (%s) -> (%s)" name (value_types parameters)
    (value_types results)

module String_pool = struct
  module String_map = Map.Make (String)

  type literal = { label : string; byte_length : int }
  type t = literal String_map.t ref

  let create () = ref String_map.empty

  let add strings bytes =
    match String_map.find_opt bytes !strings with
    | Some literal -> literal
    | None ->
        let literal =
          {
            label = ".L.data." ^ Int.to_string (String_map.cardinal !strings);
            byte_length = String.length bytes;
          }
        in
        strings := String_map.add bytes literal !strings;
        literal

  let literals strings = String_map.bindings !strings
end

module Expr = struct
  type t = { desc : Typed_ast.expr_kind }

  let create (expr : Typed_ast.expr) = { desc = expr.desc }

  let rec to_string strings { desc } =
    let to_string expr = to_string strings (create expr) in
    match desc with
    | Lit (Ast.LInt value) -> instruction ("i32.const " ^ Int32.to_string value)
    | Lit (Ast.LBool value) ->
        instruction (if value then "i32.const 1" else "i32.const 0")
    | Lit (Ast.LString value) ->
        let { String_pool.label; byte_length } =
          String_pool.add strings value
        in
        instruction ("i32.const " ^ label)
        ^ instruction ("i32.const " ^ Int.to_string byte_length)
        ^ instruction "call lo_string_new"
    | Var { slot; _ } -> instruction ("local.get " ^ Int.to_string slot)
    | Unary (op, operand) -> (
        let operand = to_string operand in
        match op with
        | Typed_ast.Ineg ->
            instruction "i32.const 0" ^ operand ^ instruction "i32.sub"
        | Not -> operand ^ instruction "i32.eqz"
        | Srev -> operand ^ instruction "call lo_string_reverse")
    | Binary (op, left, right) ->
        let left = to_string left in
        let right = to_string right in
        let operation =
          match op with
          | Typed_ast.Iadd -> instruction "i32.add"
          | Isub -> instruction "i32.sub"
          | Imul -> instruction "i32.mul"
          | Idiv -> instruction "call lo.idiv"
          | Imod -> instruction "call lo.imod"
          | Ieq | Beq -> instruction "i32.eq"
          | Ilt -> instruction "i32.lt_s"
          | Igt -> instruction "i32.gt_s"
          | And -> instruction "i32.and"
          | Or -> instruction "i32.or"
          | Sconcat -> instruction "call lo_string_concat"
          | Srepeat -> instruction "call lo_string_repeat"
          | Seq -> instruction "call lo_string_compare" ^ instruction "i32.eqz"
          | Slt ->
              instruction "call lo_string_compare"
              ^ instruction "i32.const 0" ^ instruction "i32.lt_s"
          | Sgt ->
              instruction "call lo_string_compare"
              ^ instruction "i32.const 0" ^ instruction "i32.gt_s"
        in
        left ^ right ^ operation
    | Cond (condition, yes, no) ->
        let condition = to_string condition in
        let yes = to_string yes in
        let no = to_string no in
        condition ^ instruction "if i32" ^ yes ^ instruction "else" ^ no
        ^ instruction "end_if"
    | Call (name, arguments) ->
        String.concat "" (List.map to_string arguments)
        ^ instruction ("call " ^ user_symbol name)
end

module rec Stmt : sig
  type t

  val create : Typed_ast.stmt -> t
  val to_string : String_pool.t -> break_depth:int option -> t -> string

  module Block : sig
    type t = Stmt.t Nonempty.t

    val create : Typed_ast.block -> t
    val to_string : String_pool.t -> break_depth:int option -> t -> string
  end
end = struct
  type t = { desc : Typed_ast.stmt_kind }

  let create (stmt : Typed_ast.stmt) = { desc = stmt.desc }

  module Block = struct
    type nonrec t = t Nonempty.t

    let create block = Nonempty.map Stmt.create block

    let to_string strings ~break_depth block =
      String.concat ""
        (List.map
           (Stmt.to_string strings ~break_depth)
           (Nonempty.to_list block))
  end

  let to_string strings ~break_depth { desc } =
    let expr value = Expr.to_string strings (Expr.create value) in
    let block ~break_depth body =
      Block.to_string strings ~break_depth (Block.create body)
    in
    match desc with
    | Assign ({ slot; _ }, value) ->
        expr value ^ instruction ("local.set " ^ Int.to_string slot)
    | If (condition, yes, no) ->
        let condition = expr condition in
        (* An if adds one enclosing label between a break and its loop exit. *)
        let break_depth = Option.map succ break_depth in
        let yes = block ~break_depth yes in
        let no = block ~break_depth no in
        condition ^ instruction "if" ^ yes ^ instruction "else" ^ no
        ^ instruction "end_if"
    | While (condition, body) ->
        let condition = expr condition in
        (* Inside the loop, depth 0 repeats it; depth 1 exits its enclosing block.
           A nested loop supplies its own break depth. *)
        let body = block ~break_depth:(Some 1) body in
        instruction "block" ^ instruction "loop" ^ condition
        ^ instruction "i32.eqz" ^ instruction "br_if 1" ^ body
        ^ instruction "br 0" ^ instruction "end_loop" ^ instruction "end_block"
    | Break -> (
        match break_depth with
        | Some depth -> instruction ("br " ^ Int.to_string depth)
        | None -> invalid_arg "Wasm.Stmt: break outside a loop")
    | Return value -> expr value ^ instruction "return"
    | Skip -> instruction "nop"
end

module Method_decl = struct
  type t = {
    name : string;
    parameter_count : int;
    local_count : int;
    body : Stmt.Block.t;
  }

  let create (method_decl : Typed_ast.method_decl) =
    {
      name = user_symbol method_decl.mname;
      parameter_count = List.length method_decl.formals;
      local_count = List.length method_decl.locals;
      body = Stmt.Block.create method_decl.body;
    }

  let signature method_decl =
    signature method_decl.name method_decl.parameter_count 1

  let to_string strings method_decl =
    let header =
      String.concat "\n"
        [
          "";
          Printf.sprintf ".section .text.%s,\"\",@" method_decl.name;
          ".globl " ^ method_decl.name;
          ".type " ^ method_decl.name ^ ",@function";
          method_decl.name ^ ":";
          "  " ^ signature method_decl;
          "";
        ]
    in
    let locals =
      if method_decl.local_count = 0 then ""
      else instruction (".local " ^ value_types method_decl.local_count)
    in
    let body =
      Stmt.Block.to_string strings ~break_depth:None method_decl.body
    in
    header ^ locals ^ body ^ instruction "unreachable"
    ^ instruction "end_function"
end

module Program = struct
  type t = Method_decl.t list

  let create methods = List.map Method_decl.create methods

  let runtime_signatures =
    [
      signature "lo_runtime_init" 0 0;
      signature "lo_runtime_shutdown" 0 0;
      signature "lo_string_new" 2 1;
      signature "lo_string_concat" 2 1;
      signature "lo_string_repeat" 2 1;
      signature "lo_string_compare" 2 1;
      signature "lo_string_reverse" 1 1;
    ]

  (* LiveOak division returns -1 for a zero divisor and wraps INT_MIN / -1.
     Remainder needs only the zero-divisor override: x % 0 returns x. *)
  let integer_helpers =
    {|
.section .text.lo.idiv,"",@
.globl lo.idiv
.type lo.idiv,@function
lo.idiv:
  .functype lo.idiv (i32, i32) -> (i32)
  local.get 1
  i32.eqz
  if i32
  i32.const -1
  else
  local.get 0
  i32.const -2147483648
  i32.eq
  local.get 1
  i32.const -1
  i32.eq
  i32.and
  if i32
  local.get 0
  else
  local.get 0
  local.get 1
  i32.div_s
  end_if
  end_if
  end_function

.section .text.lo.imod,"",@
.globl lo.imod
.type lo.imod,@function
lo.imod:
  .functype lo.imod (i32, i32) -> (i32)
  local.get 1
  i32.eqz
  if i32
  local.get 0
  else
  local.get 0
  local.get 1
  i32.rem_s
  end_if
  end_function
|}

  let entry =
    {|
.section .text.lo_entry,"",@
.globl lo_entry
.type lo_entry,@function
lo_entry:
  .functype lo_entry () -> (i32)
  .local i32
  call lo_runtime_init
  call lo.user.main
  local.set 0
  call lo_runtime_shutdown
  local.get 0
  end_function
|}

  let to_string methods =
    let strings = String_pool.create () in
    let signatures =
      String.concat "\n"
        (runtime_signatures
        @ [ signature "lo.idiv" 2 1; signature "lo.imod" 2 1 ]
        @ List.map Method_decl.signature methods
        @ [ signature "lo_entry" 0 1 ])
      ^ "\n"
    in
    let methods =
      String.concat "" (List.map (Method_decl.to_string strings) methods)
    in
    let data =
      String_pool.literals strings
      |> List.map (fun (bytes, { String_pool.label = name; byte_length }) ->
          (* Numeric bytes preserve UTF-8 and NUL without assembly escaping.
             Reserve storage even when the literal has length zero. *)
          let contents =
            if String.length bytes = 0 then [ "  .int8 0" ]
            else
              List.init (String.length bytes) (fun index ->
                  "  .int8 " ^ Int.to_string (Char.code bytes.[index]))
          in
          String.concat "\n"
            ([
               "";
               Printf.sprintf ".section .rodata.%s,\"\",@" name;
               ".type " ^ name ^ ",@object";
               name ^ ":";
             ]
            @ contents
            @ [ Printf.sprintf ".size %s, %d" name (max 1 byte_length); "" ]))
      |> String.concat ""
    in
    signatures ^ integer_helpers ^ methods ^ entry ^ data
end

type t = { program : Program.t; symbol_table : Symtab.t }

let create (Typed_ast.Program methods) symbol_table =
  { program = Program.create methods; symbol_table }

let to_string { program; symbol_table = _ } = Program.to_string program
let write channel wasm = output_string channel (to_string wasm)
