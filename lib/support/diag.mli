type t

exception Error of t

val errorf :
  code:Error_code.t ->
  ?loc:Loc.t ->
  ('a, Format.formatter, unit, 'b) format4 ->
  'a
(** Format a message and raise [Error]. *)

val code : t -> Error_code.t
val pp : file:string -> Format.formatter -> t -> unit

val protect : (unit -> 'a) -> ('a, t) result
(** Run a computation, catching [Error]. *)
