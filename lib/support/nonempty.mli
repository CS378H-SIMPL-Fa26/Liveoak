(** Nonempty lists, used wherever the grammar demands a [+] closure (e.g.
    Block's Stmt+), so emptiness is unrepresentable. *)

type 'a t = ( :: ) of 'a * 'a list

val hd : 'a t -> 'a
val to_list : 'a t -> 'a list
val length : 'a t -> int
val map : ('a -> 'b) -> 'a t -> 'b t
val iter : ('a -> unit) -> 'a t -> unit
