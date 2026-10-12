(** Moves that happen at once, like a call's arguments into their registers, put
    in an order that reads every source before it is overwritten. *)

type source =
  | Register of Register.t
  | Immediate of int64
  | Memory of X86.Address.t
  | Address of X86.Address.t  (** The address itself, by [lea]. *)

type move = { dst : Register.t; src : source; width : Register.width }

val emit : Buffer.t -> scratch:Register.t -> move list -> unit
(** Destinations must be distinct, and no memory source may be based on one. A
    cycle of register moves goes through [scratch], which must be neither a
    source nor a destination. *)
