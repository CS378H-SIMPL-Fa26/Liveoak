open Liveoak_support

type t = {
  src : string;
  level : Level.t;
  mutable pos : int;
  mutable line : int; (* 1-based, line of [pos] *)
  mutable lookahead : (Token.t * Loc.t) list;
}

let of_string ?(level : Level.t = Level.default) (src : string) : t =
  { src; level; pos = 0; line = 1; lookahead = [] }

let error : t -> ('a, Format.formatter, unit, 'b) format4 -> 'a =
 fun lx fmt ->
  Diag.errorf ~code:Error_code.E_PARSE_PHASE_OTHER ~loc:(Loc.of_line lx.line)
    fmt

let is_digit (c : char) : bool = c >= '0' && c <= '9'
let is_alpha (c : char) : bool = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
let is_ident_char (c : char) : bool = is_alpha c || is_digit c || c = '_'

let is_hex (c : char) : bool =
  is_digit c || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')

let at_end (lx : t) : bool = lx.pos >= String.length lx.src
let cur (lx : t) : char = lx.src.[lx.pos]
let advance (lx : t) : unit = lx.pos <- lx.pos + 1

let rec skip_trivia (lx : t) : unit =
  if at_end lx then ()
  else
    match cur lx with
    | ' ' | '\t' | '\r' ->
        advance lx;
        skip_trivia lx
    | '\n' ->
        advance lx;
        lx.line <- lx.line + 1;
        skip_trivia lx
    | '/' when lx.pos + 1 < String.length lx.src && lx.src.[lx.pos + 1] = '/' ->
        while (not (at_end lx)) && cur lx <> '\n' do
          advance lx
        done;
        skip_trivia lx
    | _ -> ()

let scan_number (lx : t) : Token.t =
  let start = lx.pos in
  while (not (at_end lx)) && is_digit (cur lx) do
    advance lx
  done;
  let text = String.sub lx.src start (lx.pos - start) in
  if String.length text > 1 && text.[0] = '0' then
    error lx "integer literal '%s' has a leading zero" text;
  (* Negation is an operator, so the literal itself must fit int32's positive
     range: at most 2147483647. Ten digits always fit OCaml's native int. *)
  if String.length text > 10 || int_of_string text > 2147483647 then
    error lx "integer literal '%s' exceeds the maximum 2147483647" text;
  Token.INT (Int32.of_int (int_of_string text))

let scan_unicode_escape (lx : t) : Uchar.t =
  (* Called just past "\u". *)
  if at_end lx || cur lx <> '{' then
    error lx "malformed \\u escape: expected '{' after \\u";
  advance lx;
  let start = lx.pos in
  while (not (at_end lx)) && is_hex (cur lx) do
    advance lx
  done;
  let digits = String.sub lx.src start (lx.pos - start) in
  if String.length digits = 0 then
    error lx "malformed \\u escape: expected at least one hex digit";
  if at_end lx || cur lx <> '}' then
    error lx "malformed \\u escape: expected '}' after the hex digits";
  advance lx;
  (* Strip leading zeros so the length bound reflects the value; U+10FFFF is
     six hex digits, so anything longer after stripping is out of range. *)
  let i = ref 0 in
  while !i < String.length digits - 1 && digits.[!i] = '0' do
    incr i
  done;
  let stripped = String.sub digits !i (String.length digits - !i) in
  let value =
    if String.length stripped > 6 then -1 else int_of_string ("0x" ^ stripped)
  in
  if not (Uchar.is_valid value) then
    Diag.errorf ~code:Error_code.E_INVALID_UNICODE_ESCAPE
      ~loc:(Loc.of_line lx.line) "\\u{%s} is not a Unicode scalar value" digits;
  Uchar.of_int value

let scan_string (lx : t) : Token.t =
  let start_loc = Loc.of_line lx.line in
  let b = Buffer.create 16 in
  advance lx (* opening quote *);
  let rec loop () =
    if at_end lx then
      Diag.errorf ~code:Error_code.E_PARSE_PHASE_OTHER ~loc:start_loc
        "unterminated string literal";
    match cur lx with
    | '"' -> advance lx
    | '\n' ->
        Diag.errorf ~code:Error_code.E_PARSE_PHASE_OTHER ~loc:start_loc
          "string literal may not span source lines"
    | '\\' ->
        advance lx;
        if at_end lx then
          Diag.errorf ~code:Error_code.E_PARSE_PHASE_OTHER ~loc:start_loc
            "unterminated string literal";
        (match cur lx with
        | '"' ->
            Buffer.add_char b '"';
            advance lx
        | '\\' ->
            Buffer.add_char b '\\';
            advance lx
        | 'n' ->
            Buffer.add_char b '\n';
            advance lx
        | 't' ->
            Buffer.add_char b '\t';
            advance lx
        | 'r' ->
            Buffer.add_char b '\r';
            advance lx
        | 'u' ->
            advance lx;
            Buffer.add_utf_8_uchar b (scan_unicode_escape lx)
        | c -> error lx "invalid escape sequence '\\%c' in string literal" c);
        loop ()
    | c when Char.code c < 0x80 ->
        Buffer.add_char b c;
        advance lx;
        loop ()
    | _ ->
        (* Multi-byte sequence: validate UTF-8 well-formedness. *)
        let d = String.get_utf_8_uchar lx.src lx.pos in
        if not (Uchar.utf_decode_is_valid d) then
          error lx "malformed UTF-8 in string literal";
        Buffer.add_utf_8_uchar b (Uchar.utf_decode_uchar d);
        lx.pos <- lx.pos + Uchar.utf_decode_length d;
        loop ()
  in
  loop ();
  Token.STRING (Buffer.contents b)

(* The LO-5 words are keywords only at LO-5, so an LO-4 program may still use
   them as identifiers. *)
let keyword_or_ident (level : Level.t) : string -> Token.t = function
  | "true" -> TRUE
  | "false" -> FALSE
  | "int" -> KW_INT
  | "bool" -> KW_BOOL
  | "String" -> KW_STRING
  | "if" -> KW_IF
  | "else" -> KW_ELSE
  | "while" -> KW_WHILE
  | "break" -> KW_BREAK
  | "return" -> KW_RETURN
  | "class" -> KW_CLASS
  | "extends" -> KW_EXTENDS
  | "this" -> KW_THIS
  | "super" -> KW_SUPER
  | "new" -> KW_NEW
  | "null" -> KW_NULL
  | "instanceof" -> KW_INSTANCEOF
  | "void" -> KW_VOID
  | "gen" when level = Lo5 -> KW_GEN
  | "yield" when level = Lo5 -> KW_YIELD
  | s -> IDENT s

let scan_ident (lx : t) : Token.t =
  let start = lx.pos in
  while (not (at_end lx)) && is_ident_char (cur lx) do
    advance lx
  done;
  keyword_or_ident lx.level (String.sub lx.src start (lx.pos - start))

let scan (lx : t) : Token.t * Loc.t =
  skip_trivia lx;
  let loc = Loc.of_line lx.line in
  if at_end lx then (Token.EOF, loc)
  else
    let tok =
      match cur lx with
      | c when is_digit c -> scan_number lx
      | c when is_alpha c -> scan_ident lx
      | '"' -> scan_string lx
      | c -> (
          advance lx;
          let simple t : Token.t = t in
          match c with
          | '{' -> simple LBRACE
          | '}' -> simple RBRACE
          | '[' -> simple LBRACKET
          | ']' -> simple RBRACKET
          | '(' -> simple LPAREN
          | ')' -> simple RPAREN
          | '.' -> simple DOT
          | ';' -> simple SEMI
          | ',' -> simple COMMA
          | '?' -> simple QUESTION
          | ':' -> simple COLON
          | '+' -> simple PLUS
          | '-' -> simple MINUS
          | '*' -> simple STAR
          | '/' -> simple SLASH
          | '%' -> simple PERCENT
          | '&' -> simple AMP
          | '|' -> simple BAR
          | '<' -> simple LT
          | '>' -> simple GT
          | '=' -> simple EQ
          | '~' -> simple TILDE
          | '!' -> simple BANG
          | c -> error lx "unexpected character '%c'" c)
    in
    (tok, loc)

let fill (lx : t) (n : int) : unit =
  while List.length lx.lookahead < n do
    lx.lookahead <- lx.lookahead @ [ scan lx ]
  done

let next (lx : t) : Token.t * Loc.t =
  match lx.lookahead with
  | tok :: rest ->
      lx.lookahead <- rest;
      tok
  | [] -> scan lx

let peek (lx : t) : Token.t * Loc.t =
  fill lx 1;
  List.hd lx.lookahead

let peek2 (lx : t) : Token.t * Loc.t =
  fill lx 2;
  List.nth lx.lookahead 1
