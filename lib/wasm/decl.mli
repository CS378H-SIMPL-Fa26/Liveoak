(** What an object declares without defining: the types of the functions it
    calls, its imports from the host, and the linker's globals. *)

type t =
  | Functype of string * Signature.t
  | Import of {
      symbol : string;
      module_ : string;
      name : string;
      signature : Signature.t;
    }
  | Global of string  (** a mutable [i32] the linker provides *)

val to_lines : t -> string list
