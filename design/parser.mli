(** Parser combinators for LiveOak-2, and the grammar written with them. Nothing
    here raises: syntax failures come back as [Lo_error.t]. *)

(** {1 The parser monad} *)

module State : sig
  type t = {
    rest : (Token.t * int) Nonempty_list.t;  (** always ends in [EOF] *)
    offset : int;  (** tokens consumed so far *)
  }
end

type failure = {
  at : int;  (** offset the failure happened at *)
  error : Lo_error.t;
}

type 'a t = State.t -> ('a * State.t, failure) result
(** A parser: remaining tokens to a value and the tokens after it, or a failure.
    Run one by applying it. *)

include Base.Monad.S with type 'a t := 'a t

(** {1 Primitives} *)

val peek : (Token.t * int) t
val next : (Token.t * int) t
val token : Token.t -> unit t
val fail : Lo_error.kind -> 'a t

(** {1 Combinators} *)

val ( *> ) : unit t -> 'a t -> 'a t
val ( <* ) : 'a t -> unit t -> 'a t
val ( <|> ) : 'a t -> 'a t -> 'a t
val choice : 'a t list -> 'a t
val option : 'a t -> 'a option t
val many : 'a t -> 'a list t
val many1 : 'a t -> 'a Nonempty_list.t t
val sep_by1 : sep:unit t -> 'a t -> 'a Nonempty_list.t t

(** {1 The grammar} *)

val parse : 'k Ast.Nonterminal.t -> 'k Ast.node t
(** The parser for one nonterminal. The witness fixes the kind of node produced:
    [parse Nonterminal.Expr] is an [[ `Expr ] Ast.node t]. *)
