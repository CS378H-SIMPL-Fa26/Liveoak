open Liveoak_support

type t

val of_string : ?level:Level.t -> string -> t
(** [level] (default [Level.default]) decides which words are keywords: LO-5
    reserves [gen] and [yield], which are ordinary identifiers below it. *)

val next : t -> Token.t * Loc.t
(** Consume and return the next token. Past the end of input this returns [EOF]
    forever. *)

val peek : t -> Token.t * Loc.t
(** One-token lookahead; does not consume. *)

val peek2 : t -> Token.t * Loc.t
(** Two-token lookahead; does not consume. *)
