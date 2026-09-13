(** The judgement on a job. *)

type t =
  | Pass
  | Fail of string
  | Error of string  (** the toolchain could not run the job *)
  | Timeout of string
  | Skipped of string  (** cancelled *)
[@@deriving sexp]

val reason : t -> string
val is_pass : t -> bool
val is_fail : t -> bool
val is_error : t -> bool

val is_bad : t -> bool
(** anything but [Pass] and [Skipped] *)

val glyph : t -> string
