type t =
  | INT of int32
  | STRING of string (* decoded value: escapes resolved, valid UTF-8 bytes *)
  | IDENT of string
  | TRUE
  | FALSE
  | KW_INT
  | KW_BOOL
  | KW_STRING
  | KW_IF
  | KW_ELSE
  | KW_WHILE
  | KW_BREAK
  | KW_RETURN
  | KW_CLASS
  | KW_EXTENDS
  | KW_THIS
  | KW_SUPER
  | KW_NEW
  | KW_NULL
  | KW_INSTANCEOF
  | KW_VOID
  | LBRACE
  | RBRACE
  | LPAREN
  | RPAREN
  | SEMI
  | COMMA
  | QUESTION
  | COLON
  | PLUS
  | MINUS
  | STAR
  | SLASH
  | PERCENT
  | AMP
  | BAR
  | LT
  | GT
  | EQ
  | TILDE
  | BANG
  | EOF

let keyword_or_ident : string -> t = function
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
  | s -> IDENT s

let keyword_text : t -> string option = function
  | TRUE -> Some "true"
  | FALSE -> Some "false"
  | KW_INT -> Some "int"
  | KW_BOOL -> Some "bool"
  | KW_STRING -> Some "String"
  | KW_IF -> Some "if"
  | KW_ELSE -> Some "else"
  | KW_WHILE -> Some "while"
  | KW_BREAK -> Some "break"
  | KW_RETURN -> Some "return"
  | KW_CLASS -> Some "class"
  | KW_EXTENDS -> Some "extends"
  | KW_THIS -> Some "this"
  | KW_SUPER -> Some "super"
  | KW_NEW -> Some "new"
  | KW_NULL -> Some "null"
  | KW_INSTANCEOF -> Some "instanceof"
  | KW_VOID -> Some "void"
  | _ -> None

let escaped_string (s : string) : string =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (fun c ->
      match c with
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\t' -> Buffer.add_string b "\\t"
      | '\r' -> Buffer.add_string b "\\r"
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b

let pp (ppf : Format.formatter) : t -> unit = function
  | INT n -> Format.fprintf ppf "INT %ld" n
  | STRING s -> Format.fprintf ppf "STRING %s" (escaped_string s)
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
  | LPAREN -> Format.pp_print_string ppf "LPAREN"
  | RPAREN -> Format.pp_print_string ppf "RPAREN"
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

(* How a token reads in an error message. *)
let describe : t -> string = function
  | INT _ -> "an integer literal"
  | STRING _ -> "a string literal"
  | IDENT s -> Printf.sprintf "identifier '%s'" s
  | EOF -> "end of input"
  | t -> (
      match keyword_text t with
      | Some kw -> Printf.sprintf "keyword '%s'" kw
      | None ->
          let sym =
            match t with
            | LBRACE -> "{"
            | RBRACE -> "}"
            | LPAREN -> "("
            | RPAREN -> ")"
            | SEMI -> ";"
            | COMMA -> ","
            | QUESTION -> "?"
            | COLON -> ":"
            | PLUS -> "+"
            | MINUS -> "-"
            | STAR -> "*"
            | SLASH -> "/"
            | PERCENT -> "%"
            | AMP -> "&"
            | BAR -> "|"
            | LT -> "<"
            | GT -> ">"
            | EQ -> "="
            | TILDE -> "~"
            | BANG -> "!"
            | INT _ | STRING _ | IDENT _ | EOF | TRUE | FALSE | KW_INT | KW_BOOL
            | KW_STRING | KW_IF | KW_ELSE | KW_WHILE | KW_BREAK | KW_RETURN
            | KW_CLASS | KW_EXTENDS | KW_THIS | KW_SUPER | KW_NEW | KW_NULL
            | KW_INSTANCEOF | KW_VOID ->
                assert false
          in
          Printf.sprintf "'%s'" sym)
