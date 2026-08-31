Token dumps: one LINE<TAB>TOKEN per line. Strings show their decoded value
re-escaped; `\u{...}` never survives lexing.

  $ liveoakc lex examples/lo0/minimal.lo
  1	KW_INT
  1	IDENT main
  1	LPAREN
  1	RPAREN
  1	LBRACE
  1	KW_RETURN
  1	INT 0
  1	SEMI
  1	RBRACE
  2	EOF

  $ liveoakc lex examples/lo0/strings.lo
  1	KW_INT
  1	IDENT main
  1	LPAREN
  1	RPAREN
  1	LBRACE
  2	KW_STRING
  2	IDENT s
  2	SEMI
  3	IDENT s
  3	EQ
  3	STRING ""
  3	SEMI
  4	IDENT s
  4	EQ
  4	STRING "plain"
  4	SEMI
  5	IDENT s
  5	EQ
  5	STRING "tab\there"
  5	SEMI
  6	IDENT s
  6	EQ
  6	STRING "newline\nhere"
  6	SEMI
  7	IDENT s
  7	EQ
  7	STRING "return\rhere"
  7	SEMI
  8	IDENT s
  8	EQ
  8	STRING "quote\"here"
  8	SEMI
  9	IDENT s
  9	EQ
  9	STRING "backslash\\here"
  9	SEMI
  10	IDENT s
  10	EQ
  10	STRING "H is H, smiley is 😀"
  10	SEMI
  11	IDENT s
  11	EQ
  11	STRING "raw unicode: héllo wörld ✓"
  11	SEMI
  12	KW_RETURN
  12	INT 0
  12	SEMI
  13	RBRACE
  14	EOF

  $ printf 'String string int if while x_1;' | liveoakc lex -
  1	KW_STRING
  1	IDENT string
  1	KW_INT
  1	KW_IF
  1	KW_WHILE
  1	IDENT x_1
  1	SEMI
  1	EOF

Comments and blank lines advance the line counter but produce no tokens.

  $ liveoakc lex examples/lo0/comments.lo
  2	KW_INT
  2	IDENT main
  2	LPAREN
  2	RPAREN
  2	LBRACE
  3	KW_INT
  3	IDENT x
  3	SEMI
  5	IDENT x
  5	EQ
  5	INT 1
  5	SEMI
  7	KW_RETURN
  7	INT 0
  7	SEMI
  8	RBRACE
  10	EOF
