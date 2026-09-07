(** Lexing and parsing failures as data: a [Code.t] category derived from a
    detailed [kind]. Nothing in [design/] raises. *)

open Sexplib0.Sexp_conv

(** {1 Error-code vocabulary, parse phase (section 5.1.1)} *)

module Code = struct
  type t =
    | E_RESERVED_KEYWORD_AS_IDENTIFIER
        (** A reserved keyword where an identifier is required. *)
    | E_MALFORMED_CLASS_DECL
        (** A [ClassDecl] missing a section, out of order, or with empty [[ ]].
        *)
    | E_MALFORMED_CONSTRUCTOR
        (** A constructor declaration whose name does not equal the enclosing
            class's name. *)
    | E_DELEGATION_BOTH_SUPER_AND_THIS
        (** A constructor body contains both a [super(...)] and a [this(...)]
            delegation. *)
    | E_DELEGATION_NOT_FIRST_STATEMENT
        (** A [super(...)] or [this(...)] delegation appears anywhere other than
            the optional first statement of a constructor body. *)
    | E_INVALID_UNICODE_ESCAPE
        (** A [\u{...}] escape above U+10FFFF or in the surrogate range. *)
    | E_PARSE_PHASE_OTHER
        (** Parse or lexer failure not covered by a more specific category. The
            sentinel for the parse phase. *)
  [@@deriving sexp_of]

  (** The code's name as written in the vocabulary, e.g.
      ["E_PARSE_PHASE_OTHER"]. *)
  let name (code : t) : string = Sexplib0.Sexp.to_string (sexp_of_t code)
end

(** {1 Detail} *)

type kind =
  (* Lexical *)
  | Unexpected_character of char
  | Leading_zero of string
  | Integer_out_of_range of string
  | Unterminated_string
  | String_spans_lines
  | Invalid_escape of char
  | Malformed_unicode_escape of string  (** what was expected *)
  | Invalid_unicode_scalar of string  (** the hex digits *)
  | Malformed_utf8
  (* Syntactic *)
  | Expected of { expected : string; found : Token.t }
  | Reserved_keyword of Token.t
  | Empty_block
[@@deriving sexp_of]

let code : kind -> Code.t = function
  | Reserved_keyword _ -> E_RESERVED_KEYWORD_AS_IDENTIFIER
  | Invalid_unicode_scalar _ -> E_INVALID_UNICODE_ESCAPE
  | Unexpected_character _ | Leading_zero _ | Integer_out_of_range _
  | Unterminated_string | String_spans_lines | Invalid_escape _
  | Malformed_unicode_escape _ | Malformed_utf8 | Expected _ | Empty_block ->
      E_PARSE_PHASE_OTHER

let message : kind -> string = function
  | Unexpected_character c -> Printf.sprintf "unexpected character '%c'" c
  | Leading_zero text ->
      Printf.sprintf "integer literal '%s' has a leading zero" text
  | Integer_out_of_range text ->
      Printf.sprintf "integer literal '%s' exceeds the maximum 2147483647" text
  | Unterminated_string -> "unterminated string literal"
  | String_spans_lines -> "string literal may not span source lines"
  | Invalid_escape c ->
      Printf.sprintf "invalid escape sequence '\\%c' in string literal" c
  | Malformed_unicode_escape what ->
      Printf.sprintf "malformed \\u escape: %s" what
  | Invalid_unicode_scalar digits ->
      Printf.sprintf "\\u{%s} is not a Unicode scalar value" digits
  | Malformed_utf8 -> "malformed UTF-8 in string literal"
  | Expected { expected; found } ->
      Printf.sprintf "expected %s but found %s" expected (Token.describe found)
  | Reserved_keyword tok ->
      Printf.sprintf "reserved %s cannot be used as an identifier"
        (Token.describe tok)
  | Empty_block -> "a block must contain at least one statement"

(** {1 The error} *)

type t = { line : int;  (** 1-based source line *) kind : kind }
[@@deriving sexp_of]

let to_string (e : t) : string =
  Printf.sprintf "line %d: error[%s]: %s" e.line
    (Code.name (code e.kind))
    (message e.kind)

(** Build the [Error] side of a result. *)
let fail ~(line : int) (kind : kind) : ('a, t) result = Error { line; kind }
