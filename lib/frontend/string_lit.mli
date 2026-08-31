val to_source : string -> string
(** Render a decoded string as an LO string literal, quotes included. The output
    must re-lex to the exact input string (roundtrip depends on this), so it may
    use only escapes the lexer accepts and must escape everything the lexer
    rejects in raw form. *)
