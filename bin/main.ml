open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
module Layout = Liveoak_ir.Layout
module Dast = Liveoak_ir.Dast
module Native = Liveoak_backend.Native
open Liveoak_interp
module Command = Core.Command

let read_input (file : string option) : string * string =
  match file with
  | None | Some "-" -> ("<stdin>", In_channel.input_all In_channel.stdin)
  | Some f -> (
      try (f, In_channel.with_open_bin f In_channel.input_all)
      with Sys_error msg ->
        prerr_endline msg;
        exit 2)

(* Run [f]; on a compile error print the diagnostic and exit 1. *)
let with_diagnostics ~(file : string) (f : unit -> 'a) : 'a =
  match Diag.protect f with
  | Ok v -> v
  | Error d ->
      Format.eprintf "%a@." (Diag.pp ~file) d;
      exit 1

let pp_token (ppf : Format.formatter) : Token.t -> unit = function
  | INT n -> Format.fprintf ppf "INT %ld" n
  | STRING s -> Format.fprintf ppf "STRING %s" (String_lit.to_source s)
  | IDENT s -> Format.fprintf ppf "IDENT %s" s
  | TRUE -> Format.pp_print_string ppf "TRUE"
  | FALSE -> Format.pp_print_string ppf "FALSE"
  | KW_INT -> Format.pp_print_string ppf "KW_INT"
  | KW_BOOL -> Format.pp_print_string ppf "KW_BOOL"
  | KW_STRING -> Format.pp_print_string ppf "KW_STRING"
  | KW_IF -> Format.pp_print_string ppf "KW_IF"
  | KW_ELSE -> Format.pp_print_string ppf "KW_ELSE"
  | KW_WHILE -> Format.pp_print_string ppf "KW_WHILE"
  | KW_BREAK -> Format.pp_print_string ppf "KW_BREAK"
  | KW_RETURN -> Format.pp_print_string ppf "KW_RETURN"
  | KW_CLASS -> Format.pp_print_string ppf "KW_CLASS"
  | KW_EXTENDS -> Format.pp_print_string ppf "KW_EXTENDS"
  | KW_THIS -> Format.pp_print_string ppf "KW_THIS"
  | KW_SUPER -> Format.pp_print_string ppf "KW_SUPER"
  | KW_NEW -> Format.pp_print_string ppf "KW_NEW"
  | KW_NULL -> Format.pp_print_string ppf "KW_NULL"
  | KW_INSTANCEOF -> Format.pp_print_string ppf "KW_INSTANCEOF"
  | KW_VOID -> Format.pp_print_string ppf "KW_VOID"
  | KW_GEN -> Format.pp_print_string ppf "KW_GEN"
  | KW_YIELD -> Format.pp_print_string ppf "KW_YIELD"
  | LBRACE -> Format.pp_print_string ppf "LBRACE"
  | RBRACE -> Format.pp_print_string ppf "RBRACE"
  | LBRACKET -> Format.pp_print_string ppf "LBRACKET"
  | RBRACKET -> Format.pp_print_string ppf "RBRACKET"
  | LPAREN -> Format.pp_print_string ppf "LPAREN"
  | RPAREN -> Format.pp_print_string ppf "RPAREN"
  | DOT -> Format.pp_print_string ppf "DOT"
  | SEMI -> Format.pp_print_string ppf "SEMI"
  | COMMA -> Format.pp_print_string ppf "COMMA"
  | QUESTION -> Format.pp_print_string ppf "QUESTION"
  | COLON -> Format.pp_print_string ppf "COLON"
  | PLUS -> Format.pp_print_string ppf "PLUS"
  | MINUS -> Format.pp_print_string ppf "MINUS"
  | STAR -> Format.pp_print_string ppf "STAR"
  | SLASH -> Format.pp_print_string ppf "SLASH"
  | PERCENT -> Format.pp_print_string ppf "PERCENT"
  | AMP -> Format.pp_print_string ppf "AMP"
  | BAR -> Format.pp_print_string ppf "BAR"
  | LT -> Format.pp_print_string ppf "LT"
  | GT -> Format.pp_print_string ppf "GT"
  | EQ -> Format.pp_print_string ppf "EQ"
  | TILDE -> Format.pp_print_string ppf "TILDE"
  | BANG -> Format.pp_print_string ppf "BANG"
  | EOF -> Format.pp_print_string ppf "EOF"

let cmd_lex (file : string option) ~(level : Level.t) : unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      let lx = Lexer.of_string ~level src in
      let rec loop () =
        let tok, loc = Lexer.next lx in
        Format.printf "%a\t%a@." Loc.pp loc pp_token tok;
        if tok <> Token.EOF then loop ()
      in
      loop ())

let parse ~(file : string) ~(level : Level.t) (src : string) : Ast.t =
  with_diagnostics ~file (fun () ->
      Parser.parse_classes (Lexer.of_string ~level src))

let cmd_parse (file : string option) ~(level : Level.t) : unit =
  let name, src = read_input file in
  Format.printf "%a@." Ast_printer.dump (parse ~file:name ~level src)

let cmd_print (file : string option) ~(level : Level.t) : unit =
  let name, src = read_input file in
  print_string (Pretty.to_string (parse ~file:name ~level src))

let rec erase_locs_expr (e : Ast.Expr.t) : Ast.Expr.t =
  let desc =
    match e.desc with
    | (Lit _ | Var _ | This | Null) as k -> k
    | New (name, args) -> New (name, List.map erase_locs_expr args)
    | MethodCall (receiver, name, args) ->
        MethodCall
          (erase_locs_expr receiver, name, List.map erase_locs_expr args)
    | SuperCall (name, args) -> SuperCall (name, List.map erase_locs_expr args)
    | Unary (op, e) -> Unary (op, erase_locs_expr e)
    | Binary (op, l, r) -> Binary (op, erase_locs_expr l, erase_locs_expr r)
    | Cond (c, a, b) ->
        Cond (erase_locs_expr c, erase_locs_expr a, erase_locs_expr b)
    | Cast (ty, e) -> Cast (ty, erase_locs_expr e)
    | InstanceOf (e, name) -> InstanceOf (erase_locs_expr e, name)
  in
  { desc; loc = Loc.dummy }

let erase_locs_var_decl (d : Ast.Var_decl.t) : Ast.Var_decl.t =
  {
    ty = d.ty;
    names = Nonempty.map (fun (n, _) -> (n, Loc.dummy)) d.names;
    loc = Loc.dummy;
  }

let rec erase_locs_stmt (s : Ast.Stmt.t) : Ast.Stmt.t =
  let desc =
    match s.desc with
    | Assign (x, e) -> Ast.Stmt.Assign (x, erase_locs_expr e)
    | CallStmt (receiver, name, args) ->
        CallStmt (erase_locs_expr receiver, name, List.map erase_locs_expr args)
    | SuperCallStmt (name, args) ->
        SuperCallStmt (name, List.map erase_locs_expr args)
    | If (c, then_, else_) ->
        If (erase_locs_expr c, erase_locs_block then_, erase_locs_block else_)
    | While (c, body) -> While (erase_locs_expr c, erase_locs_block body)
    | Break -> Break
    | Return e -> Return (erase_locs_expr e)
    | Yield e -> Yield (erase_locs_expr e)
    | Receive (x, e) -> Receive (x, erase_locs_expr e)
    | Skip -> Skip
  in
  { desc; loc = Loc.dummy }

and erase_locs_block (b : Ast.Stmt.block) : Ast.Stmt.block =
  {
    decls = List.map erase_locs_var_decl b.decls;
    stmts = Nonempty.map erase_locs_stmt b.stmts;
  }

let erase_locs_method (m : Ast.Method.t) : Ast.Method.t =
  {
    m with
    formals =
      List.map (fun (f : Ast.Formal.t) -> { f with loc = Loc.dummy }) m.formals;
    body = erase_locs_block m.body;
    loc = Loc.dummy;
  }

let erase_locs_constructor (c : Ast.Constructor.t) : Ast.Constructor.t =
  {
    c with
    formals =
      List.map (fun (f : Ast.Formal.t) -> { f with loc = Loc.dummy }) c.formals;
    delegate =
      Option.map
        (function
          | Ast.Constructor.This args ->
              Ast.Constructor.This (List.map erase_locs_expr args)
          | Super args -> Super (List.map erase_locs_expr args))
        c.delegate;
    decls = List.map erase_locs_var_decl c.decls;
    stmts = List.map erase_locs_stmt c.stmts;
    loc = Loc.dummy;
  }

let erase_locs_class (c : Ast.Class.t) : Ast.Class.t =
  {
    c with
    fields = List.map erase_locs_var_decl c.fields;
    constructors =
      Option.map (Nonempty.map erase_locs_constructor) c.constructors;
    methods = List.map erase_locs_method c.methods;
    loc = Loc.dummy;
  }

let erase_locs (program : Ast.t) : Ast.t =
  match program with
  | ClassProgram classes -> ClassProgram (List.map erase_locs_class classes)

let cmd_roundtrip (file : string option) ~(level : Level.t) : unit =
  let name, src = read_input file in
  let ast1 = parse ~file:name ~level src in
  let printed = Pretty.to_string ast1 in
  let ast2 =
    match
      Diag.protect (fun () ->
          Parser.parse_classes (Lexer.of_string ~level printed))
    with
    | Ok ast -> ast
    | Error d ->
        Format.eprintf
          "roundtrip: pretty-printed output failed to re-parse:@.%a@.--- \
           pretty output ---@.%s"
          (Diag.pp ~file:"<pretty>") d printed;
        exit 1
  in
  if erase_locs ast1 <> erase_locs ast2 then (
    Format.eprintf
      "roundtrip: ASTs differ@.--- original ---@.%a@.--- reparsed ---@.%a@."
      Ast_printer.dump ast1 Ast_printer.dump ast2;
    exit 1)

let dump_of_flags (values : string list) : Pass.dump =
  if List.mem "all" values then All
  else match values with [] -> No_dump | v :: vs -> Only Nonempty.(v :: vs)

let pipeline_ctx ~(dump_after : string list) ~(dump_on_error : bool)
    ~(stop_after : string option) : Pass.ctx =
  {
    Pass.default_ctx with
    dump = dump_of_flags dump_after;
    dump_on_error;
    stop_after;
  }

let checked_program (ctx : Pass.ctx) ~(level : Level.t) (src : string) :
    Dast.t * Layout.t =
  Lexer.of_string ~level src |> Pass.apply ctx Parser.pass
  |> Pass.apply ctx Wellformed.pass
  |> Pass.apply ctx Inherit.pass
  |> Pass.apply ctx Resolve.pass
  |> Pass.apply ctx Typecheck.pass
  |> Pass.apply ctx Entrypoint.pass
  |> Pass.apply ctx Liveoak_ir.Desugar.pass
  |> Pass.apply ctx Layout.pass

let cmd_check (file : string option) ~(ctx : Pass.ctx) ~(level : Level.t) : unit
    =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try ignore (checked_program ctx ~level src : Dast.t * Layout.t)
      with Pass.Stop -> ())

(* Both code generators consume the shared target-independent lowering. A debug
   build states in the IR what it needs from every later analysis. *)
let loir (ctx : Pass.ctx) ~(level : Level.t) ~(debug : bool) (src : string) :
    Liveoak_ir.Loir.t =
  let lower =
    if debug then Liveoak_ir.Loir_lower.debug_pass
    else Liveoak_ir.Loir_lower.pass
  in
  let program = checked_program ctx ~level src |> Pass.apply ctx lower in
  let program =
    if debug then Pass.apply ctx Liveoak_ir.Loir_keep_named.pass program
    else program
  in
  (* After Loir_keep_named, so that a debug build's named variables are live
     across a suspension and therefore still get a field to be read back from. *)
  Pass.apply ctx Liveoak_ir.Loir_generators.pass program

let assembly (ctx : Pass.ctx) ~(level : Level.t) (src : string) : string =
  loir ctx ~level ~debug:false src
  |> Liveoak_backend.Wasm.Emit.program
  |> Liveoak_backend.Wasm.Assembly.to_string

let selected (ctx : Pass.ctx) ~(level : Level.t) ~(debug : Native.debug option)
    (src : string) : Native.selected =
  loir ctx ~level ~debug:(Option.is_some debug) src
  |> Pass.apply ctx Native.select_pass

let native_assembly (ctx : Pass.ctx) ~(level : Level.t)
    ~(debug : Native.debug option) (src : string) : string =
  selected ctx ~level ~debug src |> Pass.apply ctx (Native.x86_pass debug)

(* Under -g, the source as the line table names it: the path as given, relative
   to the directory the compiler runs in. *)
let debug_source ~(debug : bool) (name : string) : Native.debug option =
  if debug then Some { Native.file = name; directory = Sys.getcwd () } else None

let cmd_loir (file : string option) ~(ctx : Pass.ctx) ~(level : Level.t) : unit
    =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try
        Format.printf "%a@." Liveoak_ir.Loir_print.pp
          (loir ctx ~level ~debug:false src)
      with Pass.Stop -> ())

let cmd_native_mir (file : string option) ~(ctx : Pass.ctx) ~(level : Level.t) :
    unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try
        Format.printf "%a" Native.pp_selected
          (selected ctx ~level ~debug:None src)
      with Pass.Stop -> ())

let cmd_native_asm (file : string option) ~(ctx : Pass.ctx) ~(level : Level.t)
    ~(debug : bool) : unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try
        print_string
          (native_assembly ctx ~level ~debug:(debug_source ~debug name) src)
      with Pass.Stop -> ())

let cmd_native_compile (file : string option) ~(ctx : Pass.ctx)
    ~(level : Level.t) ~(debug : bool) ~(out : string) ~(runtime_lib : string) :
    unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try
        let text =
          native_assembly ctx ~level ~debug:(debug_source ~debug name) src
        in
        let asm = Filename.temp_file "liveoakc-native" ".s" in
        Out_channel.with_open_bin asm (fun oc -> output_string oc text);
        let status =
          Sys.command
            (Printf.sprintf "cc -no-pie %s %s -pthread -ldl -lm -o %s"
               (Filename.quote asm)
               (Filename.quote runtime_lib)
               (Filename.quote out))
        in
        Sys.remove asm;
        if status <> 0 then exit 1
      with Pass.Stop -> ())

let cmd_asm (file : string option) ~(ctx : Pass.ctx) ~(level : Level.t) : unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try print_string (assembly ctx ~level src) with Pass.Stop -> ())

(* The object is the contract with the grader and the test runner: write the
   assembly to a temporary file and let clang encode the relocatable object. *)
let cmd_compile (file : string option) ~(ctx : Pass.ctx) ~(level : Level.t)
    ~(out : string) : unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try
        let text = assembly ctx ~level src in
        let asm = Filename.temp_file "liveoakc" ".s" in
        Out_channel.with_open_bin asm (fun oc -> output_string oc text);
        let status =
          Sys.command
            (Printf.sprintf "clang --target=wasm32-unknown-unknown -c %s -o %s"
               (Filename.quote asm) (Filename.quote out))
        in
        Sys.remove asm;
        if status <> 0 then exit 1
      with Pass.Stop -> ())

let cmd_interpret (file : string option) ~(ctx : Pass.ctx) ~(level : Level.t) :
    unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try
        let _, layout = checked_program ctx ~level src in
        match Interpreter.run layout with
        | Ok result -> exit (Int32.to_int result)
        | Error { message; exit_code } ->
            prerr_endline message;
            exit exit_code
      with Pass.Stop -> ())

(* Every subcommand takes an optional FILE; '-' or absence reads stdin. *)
let file_param : string option Command.Param.t =
  let open Command.Param in
  anon (maybe ("FILE" %: string))

(* The language level: every subcommand reads LO-4 unless told otherwise. *)
let level_param : Level.t Command.Param.t =
  let%map_open.Command lo5 =
    flag "-lo5" ~aliases:[ "--lo5" ] no_arg
      ~doc:" accept the LO-5 extensions (generators: gen, yield)"
  in
  if lo5 then Level.Lo5 else Level.Lo4

(* A native debug build. *)
let debug_param : bool Command.Param.t =
  let%map_open.Command debug =
    flag "-g" no_arg ~doc:" emit debugging information for the source"
  in
  debug

(* The pass-framework flags shared by every subcommand that runs the
   pipeline. *)
let pipeline_params : Pass.ctx Command.Param.t =
  let%map_open.Command dump_after =
    flag "-dump-after" (listed string)
      ~doc:"PASS print the IR after PASS (repeatable; 'all')"
  and dump_on_error =
    flag "-dump-on-error" no_arg
      ~doc:" print a failing pass's input IR to stderr"
  and stop_after =
    flag "-stop-after" (optional string)
      ~doc:"PASS stop the pipeline after PASS"
  in
  pipeline_ctx ~dump_after ~dump_on_error ~stop_after

let lex_command : Command.t =
  Command.basic ~summary:"dump tokens, one 'LINE<TAB>TOKEN' per line"
    (let%map_open.Command file = file_param and level = level_param in
     fun () -> cmd_lex file ~level)

let parse_command : Command.t =
  Command.basic ~summary:"parse and print the AST as s-expressions"
    (let%map_open.Command file = file_param and level = level_param in
     fun () -> cmd_parse file ~level)

let print_command : Command.t =
  Command.basic ~summary:"parse and pretty-print back to LO source"
    (let%map_open.Command file = file_param and level = level_param in
     fun () -> cmd_print file ~level)

let roundtrip_command : Command.t =
  Command.basic
    ~summary:"parse, pretty-print, re-parse; fail if the ASTs differ"
    (let%map_open.Command file = file_param and level = level_param in
     fun () -> cmd_roundtrip file ~level)

let check_command : Command.t =
  Command.basic
    ~summary:
      "run the compiler pipeline (parse, wellformed, inherit, resolve, \
       typecheck, entrypoint, layout)"
    (let%map_open.Command file = file_param
     and ctx = pipeline_params
     and level = level_param in
     fun () -> cmd_check file ~ctx ~level)

let interpret_command : Command.t =
  Command.basic ~summary:"check and execute an LO program with the tree walker"
    (let%map_open.Command file = file_param
     and ctx = pipeline_params
     and level = level_param in
     fun () -> cmd_interpret file ~ctx ~level)

let asm_command : Command.t =
  Command.basic ~summary:"emit LLVM-style WebAssembly assembly for clang"
    (let%map_open.Command file = file_param
     and ctx = pipeline_params
     and level = level_param in
     fun () -> cmd_asm file ~ctx ~level)

let compile_command : Command.t =
  Command.basic
    ~summary:"compile to a relocatable WebAssembly object (assembled by clang)"
    (let%map_open.Command file = file_param
     and ctx = pipeline_params
     and level = level_param
     and out = flag "-o" (required string) ~doc:"FILE the object to write" in
     fun () -> cmd_compile file ~ctx ~level ~out)

let loir_command : Command.t =
  Command.basic ~summary:"lower the checked program and dump LOIR"
    (let%map_open.Command file = file_param
     and ctx = pipeline_params
     and level = level_param in
     fun () -> cmd_loir file ~ctx ~level)

let native_mir_command : Command.t =
  Command.basic
    ~summary:"select x86-64 instructions and dump them before allocation"
    (let%map_open.Command file = file_param
     and ctx = pipeline_params
     and level = level_param in
     fun () -> cmd_native_mir file ~ctx ~level)

let native_asm_command : Command.t =
  Command.basic ~summary:"emit x86-64 System V assembly"
    (let%map_open.Command file = file_param
     and ctx = pipeline_params
     and level = level_param
     and debug = debug_param in
     fun () -> cmd_native_asm file ~ctx ~level ~debug)

let native_compile_command : Command.t =
  Command.basic ~summary:"compile and statically link a native executable"
    (let%map_open.Command file = file_param
     and ctx = pipeline_params
     and level = level_param
     and debug = debug_param
     and out = flag "-o" (required string) ~doc:"FILE executable to write"
     and runtime_lib =
       flag "-runtime-lib" (required string) ~doc:"FILE native liblo_runtime.a"
     in
     fun () -> cmd_native_compile file ~ctx ~level ~debug ~out ~runtime_lib)

let command : Command.t =
  Command.group ~summary:"The LiveOak compiler"
    [
      ("lex", lex_command);
      ("parse", parse_command);
      ("print", print_command);
      ("roundtrip", roundtrip_command);
      ("check", check_command);
      ("interpret", interpret_command);
      ("asm", asm_command);
      ("compile", compile_command);
      ("loir", loir_command);
      ("native-mir", native_mir_command);
      ("native-asm", native_asm_command);
      ("native-compile", native_compile_command);
    ]

let () = Command_unix.run command
