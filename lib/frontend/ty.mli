type t =
  | Int
  | Bool
  | String
  | Class of string
  | Null
      (** The type of [null]: below every class type. Never written in source;
          only the typechecker produces it. *)
  | Void

val equal : t -> t -> bool

val to_string : t -> string
(** The source spelling; [Null] prints as [null]. *)
