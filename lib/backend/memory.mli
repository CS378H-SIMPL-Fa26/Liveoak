(** What the object's memory holds for a program, decided before any code is
    emitted: the literal bytes it refers to, and the frame of every function.
    With these, emission is lookups. *)

open Liveoak_sema
module Layout := Liveoak_ir.Layout

type t

val of_program : Typed_ast.t * Layout.t -> t
val layout : t -> Layout.t

(** {1 Literals}

    The program's string literals, the method names the null-receiver abort
    prints, and the words [err] prints. Each distinct string is emitted once. *)

val literal : t -> string -> Wasm.Body.t
(** Push the literal's address and byte length. *)

val literals : t -> Wasm.Data.t list

(** {1 Frames} *)

val frame : t -> string -> Frame.t
(** By the function's symbol. Every method, every constructor, and [lo.start].
*)
