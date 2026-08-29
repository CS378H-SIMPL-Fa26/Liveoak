open Liveoak_support
open Liveoak_frontend

let usage_exit () : 'a =
  prerr_endline
    "usage: liveoakc <command> [FILE] [options]\n\n\
     commands:\n\
    \  lex        dump tokens, one 'LINE<TAB>TOKEN' per line\n\
    \  parse      parse and print the AST as s-expressions\n\
    \  print      parse and pretty-print back to LO source\n\
    \  roundtrip  parse, pretty-print, re-parse; fail if the ASTs differ\n\
    \  check      run the compiler pipeline\n\n\
     options (check):\n\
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

let cmd_lex (file : string option) : unit =
  let name, src = read_input file in
  with_diagnostics ~file:name (fun () ->
      let lx = Lexer.of_string src in
      let rec loop () =
        let tok, loc = Lexer.next lx in
        Format.printf "%d\t%a@." loc Token.pp tok;
        if tok <> Token.EOF then loop ()
      in
      loop ())

let parse ~(file : string) (src : string) : Ast.t =
  with_diagnostics ~file (fun () -> Parser.parse (Lexer.of_string src))

let cmd_parse (file : string option) : unit =
  let name, src = read_input file in
  Format.printf "%a@." Ast.dump (parse ~file:name src)

let cmd_print (file : string option) : unit =
  let name, src = read_input file in
  print_string (Pretty.to_string (parse ~file:name src))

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
  if Ast.erase_locs ast1 <> Ast.erase_locs ast2 then (
    Format.eprintf
      "roundtrip: ASTs differ@.--- original ---@.%a@.--- reparsed ---@.%a@."
      Ast.dump ast1 Ast.dump ast2;
    exit 1)

let dump_of_flags (values : string list) : Pass.dump =
  if List.mem "all" values then All
  else match values with [] -> No_dump | v :: vs -> Only Nonempty.(v :: vs)

let cmd_check (file : string option) ~(dump_after : string list)
    ~(dump_on_error : bool) ~(stop_after : string option) : unit =
  let name, src = read_input file in
  let ctx =
    {
      Pass.default_ctx with
      dump = dump_of_flags dump_after;
      dump_on_error;
      stop_after;
    }
  in
  with_diagnostics ~file:name (fun () ->
      try
        let (_ : Ast.t) =
          Lexer.of_string src |> Pass.apply ctx Parser.pass
          |> Pass.apply ctx Wellformed.pass
        in
        ()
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
      let check_specs =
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
      let specs = common_specs @ if cmd = "check" then check_specs else [] in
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
      | "check" ->
          cmd_check !file ~dump_after:!dump_after ~dump_on_error:!dump_on_error
            ~stop_after:!stop_after
      | _ -> usage_exit ())
  | _ -> usage_exit ()
