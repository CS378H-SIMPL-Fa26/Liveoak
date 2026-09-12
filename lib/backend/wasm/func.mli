(** A defined function: its symbol, type, extra [i32] locals, and body. *)

type t = {
  symbol : string;
  signature : Signature.t;
  locals : int;  (** wasm locals after the parameters *)
  body : Instr.t list;
}

val to_string : t -> string
(** The function's own text section, ending in [end_function]. *)
