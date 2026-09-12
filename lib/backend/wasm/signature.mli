(** A function type. Every LO value is an [i32], so a signature is two counts:
    the parameters and the results (0 or 1). *)

type t = { params : int; results : int }

val to_string : t -> string
(** ["(i32, i32) -> (i32)"] *)
