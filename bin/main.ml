open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Liveoak_interp

let usage_exit () : 'a =
  prerr_endline
    "usage: liveoakc <command> [FILE] [options]\n\n\
     commands:\n\
    \  lex        dump tokens, one 'LINE<TAB>TOKEN' per line\n\
    \  parse      parse and print the AST as s-expressions\n\
    \  print      parse and pretty-print back to LO source\n\
    \  roundtrip  parse, pretty-print, re-parse; fail if the ASTs differ\n\
    \  check      run the compiler pipeline (parse, wellformed, resolve, \
     typecheck)\n\
    \  interpret  check and execute an LO program with the tree walker\n\n\
     options (check/interpret):\n\
    \  --dump-after=PASS   print the IR after PASS (repeatable; 'all')\n\
    \  --dump-on-error     print a failing pass's input IR to stderr\n\
    \  --stop-after=PASS   stop the pipeline after PASS\n\n\
     FILE omitted or '-' reads from stdin.";
  exit 2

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

let cmd_lex (file : string option) : unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      let lx = Lexer.of_string src in
      let rec loop () =
        let tok, loc = Lexer.next lx in
        Format.printf "%a\t%a@." Loc.pp loc pp_token tok;
        if tok <> Token.EOF then loop ()
      in
      loop ())

let parse ~(file : string) (src : string) : Ast.t =
  with_diagnostics ~file (fun () -> Parser.parse (Lexer.of_string src))

let cmd_parse (file : string option) : unit =
  let name, src = read_input file in
  Format.printf "%a@." Ast_printer.dump (parse ~file:name src)

let cmd_print (file : string option) : unit =
  let name, src = read_input file in
  print_string (Pretty.to_string (parse ~file:name src))

let rec erase_locs_expr (e : Ast.expr) : Ast.expr =
  let desc =
    match e.desc with
    | (Ast.Lit _ | Ast.Var _ | Ast.This | Ast.Null) as k -> k
    | Call (f, args) -> Ast.Call (f, List.map erase_locs_expr args)
    | New (name, args) -> New (name, List.map erase_locs_expr args)
    | MethodCall (receiver, name, args) ->
        MethodCall
          ( erase_locs_receiver receiver,
            name,
            List.map erase_locs_expr args )
    | Unary (op, e) -> Ast.Unary (op, erase_locs_expr e)
    | Binary (op, l, r) -> Binary (op, erase_locs_expr l, erase_locs_expr r)
    | Cond (c, a, b) ->
        Cond (erase_locs_expr c, erase_locs_expr a, erase_locs_expr b)
  in
  { desc; eloc = Loc.dummy }

and erase_locs_receiver = function
  | Ast.RVar name -> Ast.RVar name
  | RThis -> RThis
  | RExpr expr -> RExpr (erase_locs_expr expr)

let erase_locs_var_decl (d : Ast.var_decl) : Ast.var_decl =
  {
    vty = d.vty;
    names = Nonempty.map (fun (n, _) -> (n, Loc.dummy)) d.names;
    dloc = Loc.dummy;
  }

let rec erase_locs_stmt (s : Ast.stmt) : Ast.stmt =
  let desc =
    match s.desc with
    | Ast.Assign (x, e) -> Ast.Assign (x, erase_locs_expr e)
    | CallStmt (receiver, name, args) ->
        CallStmt
          ( erase_locs_receiver receiver,
            name,
            List.map erase_locs_expr args )
    | ThisCtor args -> ThisCtor (List.map erase_locs_expr args)
    | If (c, then_, else_) ->
        If (erase_locs_expr c, erase_locs_block then_, erase_locs_block else_)
    | While (c, body) -> While (erase_locs_expr c, erase_locs_block body)
    | Break -> Break
    | Return e -> Return (erase_locs_expr e)
    | Skip -> Skip
  in
  { desc; sloc = Loc.dummy }

and erase_locs_block (b : Ast.block) : Ast.block =
  {
    bdecls = List.map erase_locs_var_decl b.bdecls;
    stmts = Nonempty.map erase_locs_stmt b.stmts;
  }

let erase_locs_method (m : Ast.method_decl) : Ast.method_decl =
  {
    m with
    formals =
      List.map (fun (f : Ast.formal) -> { f with floc = Loc.dummy }) m.formals;
    body = erase_locs_block m.body;
    mloc = Loc.dummy;
  }

let erase_locs_constructor (c : Ast.constructor_decl) : Ast.constructor_decl =
  {
    c with
    formals =
      List.map (fun (f : Ast.formal) -> { f with floc = Loc.dummy }) c.formals;
    body = erase_locs_block c.body;
    cloc = Loc.dummy;
  }

let erase_locs_class (c : Ast.class_decl) : Ast.class_decl =
  {
    c with
    fields = List.map erase_locs_var_decl c.fields;
    constructors = Option.map (List.map erase_locs_constructor) c.constructors;
    methods = List.map erase_locs_method c.methods;
    cloc = Loc.dummy;
  }

let erase_locs (program : Ast.t) : Ast.t =
  match program with
  | Ast.Program methods -> Program (List.map erase_locs_method methods)
  | ClassProgram classes -> ClassProgram (List.map erase_locs_class classes)

let cmd_roundtrip (file : string option) : unit =
  let name, src = read_input file in
  let ast1 = parse ~file:name src in
  let printed = Pretty.to_string ast1 in
  let ast2 =
    match Diag.protect (fun () -> Parser.parse (Lexer.of_string printed)) with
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

let checked_program (ctx : Pass.ctx) (src : string) : Typed_ast.t =
  Lexer.of_string src |> Pass.apply ctx Parser.pass
  |> Pass.apply ctx Wellformed.pass
  |> Pass.apply ctx Resolve.pass
  |> Pass.apply ctx Typecheck.pass
  |> Pass.apply ctx Entrypoint.pass

let cmd_check (file : string option) ~(ctx : Pass.ctx) : unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try ignore (checked_program ctx src : Typed_ast.t) with Pass.Stop -> ())

let cmd_interpret (file : string option) ~(ctx : Pass.ctx) : unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      try
        match Interpreter.run (checked_program ctx src) with
        | Ok result -> exit (Int32.to_int result)
        | Error { message; exit_code } ->
            prerr_endline message;
            exit exit_code
      with Pass.Stop -> ())

let () =
  match Array.to_list Sys.argv with
  | argv0 :: cmd :: rest -> (
      let file = ref None
      and dump_after = ref []
      and dump_on_error = ref false
      and stop_after = ref None in
      let anon arg =
        if Option.is_none !file then file := Some arg
        else raise (Arg.Bad "at most one FILE argument")
      in
      let common_specs =
        [ ("-", Arg.Unit (fun () -> anon "-"), " read from stdin") ]
      in
      let pipeline_specs =
        [
          ( "--dump-after",
            Arg.String (fun v -> dump_after := !dump_after @ [ v ]),
            "PASS print the IR after PASS (repeatable; 'all')" );
          ( "--dump-on-error",
            Arg.Set dump_on_error,
            " print a failing pass's input IR to stderr" );
          ( "--stop-after",
            Arg.String (fun v -> stop_after := Some v),
            "PASS stop the pipeline after PASS" );
        ]
      in
      let has_pipeline_options = cmd = "check" || cmd = "interpret" in
      let specs =
        common_specs @ if has_pipeline_options then pipeline_specs else []
      in
      (try
         Arg.parse_argv ~current:(ref 0)
           (Array.of_list (argv0 :: rest))
           specs anon "liveoakc"
       with Arg.Bad _ | Arg.Help _ -> usage_exit ());
      match cmd with
      | "lex" -> cmd_lex !file
      | "parse" -> cmd_parse !file
      | "print" -> cmd_print !file
      | "roundtrip" -> cmd_roundtrip !file
      | "check" | "interpret" ->
          let ctx =
            pipeline_ctx ~dump_after:!dump_after ~dump_on_error:!dump_on_error
              ~stop_after:!stop_after
          in
          if cmd = "check" then cmd_check !file ~ctx
          else cmd_interpret !file ~ctx
      | _ -> usage_exit ())
  | _ -> usage_exit ()
