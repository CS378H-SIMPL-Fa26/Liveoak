(** Pure lexer: ['a t] scans an immutable [State.t] and can fail with a
    [Lo_error.t]; [tokenize] runs it to [EOF]. *)

(* ---- The scanning monad ------------------------------------------------ *)

module State = struct
  type t = { src : string; pos : int; line : int }
end

module T = struct
  type 'a t = State.t -> ('a * State.t, Lo_error.t) result

  let return (x : 'a) : 'a t = fun s -> Ok (x, s)

  let bind (m : 'a t) ~(f : 'a -> 'b t) : 'b t =
   fun s -> match m s with Ok (x, s') -> f x s' | Error e -> Error e

  let map = `Define_using_bind
end

include T
include Base.Monad.Make (T)
open Let_syntax

let run (m : 'a t) (s : State.t) : ('a * State.t, Lo_error.t) result = m s
let get : State.t t = fun s -> Ok (s, s)
let put (s : State.t) : unit t = fun _ -> Ok ((), s)
let modify (f : State.t -> State.t) : unit t = fun s -> Ok ((), f s)

let fail_at ~(line : int) (kind : Lo_error.kind) : 'a t =
 fun _ -> Error { line; kind }

(* ---- Primitive scanning operations ------------------------------------- *)

(** The character [n] positions ahead, if any. *)
let peek_char_at (n : int) : char option t =
  let%map st = get in
  let i = st.pos + n in
  if i < String.length st.src then Some st.src.[i] else None

let peek_char : char option t = peek_char_at 0
let current_line : int t = map get ~f:(fun st -> st.line)

let advance ?(by = 1) () : unit t =
  modify (fun st -> { st with pos = st.pos + by })

let newline : unit t = modify (fun st -> { st with line = st.line + 1 })

(** The run of characters satisfying [p] at the current position; advances past
    it. *)
let take (p : char -> bool) : string t =
  let%bind st = get in
  let rec stop i =
    if i < String.length st.src && p st.src.[i] then stop (i + 1) else i
  in
  let n = stop st.pos - st.pos in
  let%map () = advance ~by:n () in
  String.sub st.src st.pos n

(* ---- Character classes (P51, P53) -------------------------------------- *)

let is_digit = function '0' .. '9' -> true | _ -> false
let is_alpha = function 'a' .. 'z' | 'A' .. 'Z' -> true | _ -> false
let is_ident_char c = is_alpha c || is_digit c || c = '_'

let is_hex = function
  | '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true
  | _ -> false

(* ---- Tables ------------------------------------------------------------ *)

let keywords : (string * Token.t) list =
  [
    ("true", TRUE);
    ("false", FALSE);
    ("int", KW_INT);
    ("bool", KW_BOOL);
    ("String", KW_STRING);
    ("if", KW_IF);
    ("else", KW_ELSE);
    ("while", KW_WHILE);
    ("break", KW_BREAK);
    ("return", KW_RETURN);
    ("class", KW_CLASS);
    ("extends", KW_EXTENDS);
    ("this", KW_THIS);
    ("super", KW_SUPER);
    ("new", KW_NEW);
    ("null", KW_NULL);
    ("instanceof", KW_INSTANCEOF);
    ("void", KW_VOID);
  ]

let symbols : (char * Token.t) list =
  [
    ('{', LBRACE);
    ('}', RBRACE);
    ('(', LPAREN);
    (')', RPAREN);
    (';', SEMI);
    (',', COMMA);
    ('?', QUESTION);
    (':', COLON);
    ('+', PLUS);
    ('-', MINUS);
    ('*', STAR);
    ('/', SLASH);
    ('%', PERCENT);
    ('&', AMP);
    ('|', BAR);
    ('<', LT);
    ('>', GT);
    ('=', EQ);
    ('~', TILDE);
    ('!', BANG);
  ]

(** C-style escapes other than [\u{...}], decoded. *)
let escapes : (char * string) list =
  [ ('"', "\""); ('\\', "\\"); ('n', "\n"); ('t', "\t"); ('r', "\r") ]

(* ---- Scanning ---------------------------------------------------------- *)

(** Whitespace and [//] comments; counts newlines. *)
let rec skip_trivia () : unit t =
  match%bind peek_char with
  | Some (' ' | '\t' | '\r') ->
      let%bind () = advance () in
      skip_trivia ()
  | Some '\n' ->
      let%bind () = advance () in
      let%bind () = newline in
      skip_trivia ()
  | Some '/' -> (
      match%bind peek_char_at 1 with
      | Some '/' ->
          let%bind st = get in
          let eol =
            Option.value
              (String.index_from_opt st.src st.pos '\n')
              ~default:(String.length st.src)
          in
          let%bind () = put { st with pos = eol } in
          skip_trivia ()
      | _ -> return ())
  | _ -> return ()

(* P51  Num -> [0-9]+  Negation is an operator, so the literal itself must fit
   int32's positive range; [Int32.of_string_opt] enforces that bound. *)
let scan_number : Token.t t =
  let%bind line = current_line in
  let%bind text = take is_digit in
  if String.length text > 1 && text.[0] = '0' then
    fail_at ~line (Leading_zero text)
  else
    match Int32.of_string_opt text with
    | Some n -> return (Token.INT n)
    | None -> fail_at ~line (Integer_out_of_range text)

(* P53  Identifier -> [a-zA-Z][a-zA-Z0-9_]*  unless it is a keyword. *)
let scan_ident : Token.t t =
  let%map text = take is_ident_char in
  Option.value (List.assoc_opt text keywords) ~default:(Token.IDENT text)

(* [\u{H...}], entered just past the [u]. *)
let scan_unicode_escape : Uchar.t t =
  let expect_char c ~what =
    let%bind line = current_line in
    match%bind peek_char with
    | Some c' when c' = c -> advance ()
    | _ ->
        fail_at ~line
          (Malformed_unicode_escape (Printf.sprintf "expected '%c' %s" c what))
  in
  let%bind () = expect_char '{' ~what:"after \\u" in
  let%bind line = current_line in
  let%bind digits = take is_hex in
  let%bind () =
    if digits = "" then
      fail_at ~line (Malformed_unicode_escape "expected at least one hex digit")
    else return ()
  in
  let%bind () = expect_char '}' ~what:"after the hex digits" in
  match int_of_string_opt ("0x" ^ digits) with
  | Some v when Uchar.is_valid v -> return (Uchar.of_int v)
  | _ -> fail_at ~line (Invalid_unicode_scalar digits)

let utf_8_of_uchar (u : Uchar.t) : string =
  let b = Buffer.create 4 in
  Buffer.add_utf_8_uchar b u;
  Buffer.contents b

(* P52  String -> " (string char)* "  Decoded: escapes resolved, UTF-8
   validated. Entered at the opening quote. *)
let scan_string : Token.t t =
  let%bind start_line = current_line in
  let unterminated () = fail_at ~line:start_line Unterminated_string in
  let rec go pieces =
    match%bind peek_char with
    | None -> unterminated ()
    | Some '"' ->
        let%map () = advance () in
        Token.STRING (String.concat "" (List.rev pieces))
    | Some '\n' -> fail_at ~line:start_line String_spans_lines
    | Some '\\' -> (
        let%bind () = advance () in
        match%bind peek_char with
        | None -> unterminated ()
        | Some 'u' ->
            let%bind () = advance () in
            let%bind u = scan_unicode_escape in
            go (utf_8_of_uchar u :: pieces)
        | Some c -> (
            match List.assoc_opt c escapes with
            | Some s ->
                let%bind () = advance () in
                go (s :: pieces)
            | None ->
                let%bind line = current_line in
                fail_at ~line (Invalid_escape c)))
    | Some c when Char.code c < 0x80 ->
        let%bind () = advance () in
        go (String.make 1 c :: pieces)
    | Some _ ->
        (* Multi-byte sequence: validate, then keep the bytes as they are. *)
        let%bind st = get in
        let d = String.get_utf_8_uchar st.src st.pos in
        if not (Uchar.utf_decode_is_valid d) then
          fail_at ~line:st.line Malformed_utf8
        else
          let n = Uchar.utf_decode_length d in
          let%bind () = advance ~by:n () in
          go (String.sub st.src st.pos n :: pieces)
  in
  let%bind () = advance () in
  go []

(** One token, with the line it starts on. *)
let scan : (Token.t * int) t =
  let%bind () = skip_trivia () in
  let%bind line = current_line in
  let%map tok =
    match%bind peek_char with
    | None -> return Token.EOF
    | Some c when is_digit c -> scan_number
    | Some c when is_alpha c -> scan_ident
    | Some '"' -> scan_string
    | Some c -> (
        match List.assoc_opt c symbols with
        | Some tok ->
            let%map () = advance () in
            tok
        | None -> fail_at ~line (Unexpected_character c))
  in
  (tok, line)

(** Every token of the source in order, ending with [EOF]. Nonempty because
    [EOF] is always there, which is what lets the cursor below never run dry. *)
let tokenize (src : string) :
    ((Token.t * int) Nonempty_list.t, Lo_error.t) result =
  let rec loop acc =
    match%bind scan with
    | (EOF, _) as eof ->
        return (Nonempty_list.reverse (Nonempty_list.create eof acc))
    | tok -> loop (tok :: acc)
  in
  Result.map fst (run (loop []) { src; pos = 0; line = 1 })
