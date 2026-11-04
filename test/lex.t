Token dumps: one LINE<TAB>TOKEN per line. Strings show their decoded value
re-escaped; `\u{...}` never survives lexing.

  $ liveoakc lex examples/lo0/minimal.lo
  1	KW_CLASS
  1	IDENT Main
  1	LPAREN
  1	RPAREN
  1	LBRACE
  2	KW_INT
  2	IDENT main
  2	LPAREN
  2	RPAREN
  2	LBRACE
  2	KW_RETURN
  2	INT 0
  2	SEMI
  2	RBRACE
  4	RBRACE
  5	EOF

  $ liveoakc lex examples/lo0/strings.lo
  1	KW_CLASS
  1	IDENT Main
  1	LPAREN
  1	RPAREN
  1	LBRACE
  2	KW_INT
  2	IDENT main
  2	LPAREN
  2	RPAREN
  2	LBRACE
  3	KW_STRING
  3	IDENT s
  3	SEMI
  4	IDENT s
  4	EQ
  4	STRING ""
  4	SEMI
  5	IDENT s
  5	EQ
  5	STRING "plain"
  5	SEMI
  6	IDENT s
  6	EQ
  6	STRING "tab\there"
  6	SEMI
  7	IDENT s
  7	EQ
  7	STRING "newline\nhere"
  7	SEMI
  8	IDENT s
  8	EQ
  8	STRING "return\rhere"
  8	SEMI
  9	IDENT s
  9	EQ
  9	STRING "quote\"here"
  9	SEMI
  10	IDENT s
  10	EQ
  10	STRING "backslash\\here"
  10	SEMI
  11	IDENT s
  11	EQ
  11	STRING "H is H, smiley is 😀"
  11	SEMI
  12	IDENT s
  12	EQ
  12	STRING "raw unicode: héllo wörld ✓"
  12	SEMI
  13	KW_RETURN
  13	INT 0
  13	SEMI
  14	RBRACE
  16	RBRACE
  17	EOF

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
  1	KW_CLASS
  1	IDENT Main
  1	LPAREN
  1	RPAREN
  1	LBRACE
  3	KW_INT
  3	IDENT main
  3	LPAREN
  3	RPAREN
  3	LBRACE
  4	KW_INT
  4	IDENT x
  4	SEMI
  6	IDENT x
  6	EQ
  6	INT 1
  6	SEMI
  8	KW_RETURN
  8	INT 0
  8	SEMI
  9	RBRACE
  12	RBRACE
  13	EOF

`gen` and `yield` are reserved only at LO-5; below it they are identifiers.

  $ printf 'gen yield generate\n' | liveoakc lex -
  1	IDENT gen
  1	IDENT yield
  1	IDENT generate
  2	EOF

  $ printf 'gen yield generate\n' | liveoakc lex -lo5 -
  1	KW_GEN
  1	KW_YIELD
  1	IDENT generate
  2	EOF
