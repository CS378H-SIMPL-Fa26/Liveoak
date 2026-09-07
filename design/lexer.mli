(** Pure lexer: ['a t] scans the state and can fail with a [Lo_error.t]. *)

(** {1 The scanning monad} *)

module State : sig
  type t = { src : string; pos : int; line : int  (** 1-based *) }
end

type 'a t = State.t -> ('a * State.t, Lo_error.t) result
(** A scanning step: given the state, either a value and the next state, or an
    error. *)

include Base.Monad.S with type 'a t := 'a t

val run : 'a t -> State.t -> ('a * State.t, Lo_error.t) result

(** {1 Scanning} *)

val scan : (Token.t * int) t
(** Skip whitespace and comments, then one token with the line it starts on;
    [EOF] at end of input. *)

val tokenize : string -> ((Token.t * int) Nonempty_list.t, Lo_error.t) result
(** Every token of the source in order, ending with [EOF]; or the first lexical
    error. Nonempty because [EOF] is always present. *)
