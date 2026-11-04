open Liveoak_support
open Liveoak_frontend

let lex_first src = fst (Lexer.next (Lexer.of_string src))

let fails_with code src =
  match Diag.protect (fun () -> lex_first src) with
  | Error d -> Diag.code d = code
  | Ok _ -> false

let () =
  (* int32 boundaries: max literal is 2^31 - 1; no leading zeros; 0 is fine *)
  assert (lex_first "2147483647" = Token.INT 2147483647l);
  assert (lex_first "0" = Token.INT 0l);
  assert (fails_with E_PARSE_PHASE_OTHER "2147483648");
  assert (fails_with E_PARSE_PHASE_OTHER "99999999999999999999");
  assert (fails_with E_PARSE_PHASE_OTHER "007");
  assert (fails_with E_PARSE_PHASE_OTHER "00");

  let str s = Token.STRING s in
  assert (lex_first "\"\\u{0}\"" = str "\x00");
  assert (lex_first "\"\\u{D7FF}\"" = str "\xed\x9f\xbf");
  assert (lex_first "\"\\u{E000}\"" = str "\xee\x80\x80");
  assert (lex_first "\"\\u{10FFFF}\"" = str "\xf4\x8f\xbf\xbf");
  assert (lex_first "\"\\u{0010FFFF}\"" = str "\xf4\x8f\xbf\xbf");
  assert (fails_with E_INVALID_UNICODE_ESCAPE "\"\\u{D800}\"");
  assert (fails_with E_INVALID_UNICODE_ESCAPE "\"\\u{DFFF}\"");
  assert (fails_with E_INVALID_UNICODE_ESCAPE "\"\\u{110000}\"");
  assert (fails_with E_INVALID_UNICODE_ESCAPE "\"\\u{FFFFFFFFFF}\"");
  assert (fails_with E_PARSE_PHASE_OTHER "\"\\u{}\"");
  assert (fails_with E_PARSE_PHASE_OTHER "\"\\u{12\"");
  assert (fails_with E_PARSE_PHASE_OTHER "\"\\uABCD\"");

  assert (lex_first "\"\\u{48}\"" = str "H");
  assert (lex_first "\"\\u{1f600}\"" = lex_first "\"\\u{1F600}\"");

  let lx = Lexer.of_string "x" in
  assert (fst (Lexer.next lx) = Token.IDENT "x");
  assert (fst (Lexer.next lx) = Token.EOF);
  assert (fst (Lexer.next lx) = Token.EOF);
  assert (fst (Lexer.peek lx) = Token.EOF);
  assert (fst (Lexer.peek2 lx) = Token.EOF);

  let lx = Lexer.of_string "a b c" in
  assert (fst (Lexer.peek lx) = Token.IDENT "a");
  assert (fst (Lexer.peek2 lx) = Token.IDENT "b");
  assert (fst (Lexer.next lx) = Token.IDENT "a");
  assert (fst (Lexer.next lx) = Token.IDENT "b");
  assert (fst (Lexer.next lx) = Token.IDENT "c");

  let lx = Lexer.of_string "a // c\n\nb" in
  let _, l1 = Lexer.next lx in
  let _, l2 = Lexer.next lx in
  assert (l1 = Loc.of_line 1 && l2 = Loc.of_line 3);

  (* [gen] and [yield] are keywords at LO-5 only. *)
  let lex_at level src = fst (Lexer.next (Lexer.of_string ~level src)) in
  assert (lex_first "gen" = Token.IDENT "gen");
  assert (lex_first "yield" = Token.IDENT "yield");
  assert (lex_at Lo5 "gen" = Token.KW_GEN);
  assert (lex_at Lo5 "yield" = Token.KW_YIELD);
  assert (lex_at Lo4 "gen" = Token.IDENT "gen");
  assert (lex_at Lo5 "general" = Token.IDENT "general");
  assert (lex_at Lo5 "yields" = Token.IDENT "yields");

  print_endline "test_lexer: all assertions passed"
