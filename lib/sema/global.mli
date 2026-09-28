open Liveoak_frontend

(** The preamble bindings: [In] has type Input; [Out] and [Err] have type
    Output. *)

type t = In | Out | Err

val name : t -> string
val ty : t -> Ty.t
val find : string -> t option
