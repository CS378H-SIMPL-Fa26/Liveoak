type t

val dummy : t
val of_line : int -> t

val line : t -> int
(** 0 for [dummy]. *)

val pp : Format.formatter -> t -> unit
