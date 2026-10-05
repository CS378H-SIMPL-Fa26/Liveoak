type t
(** Stack layout for the spill-everything backend. Offsets are positive
    distances below rbp. Pointer homes form the inline shadow-root array. *)

type home

val create : Liveoak_ir.Loir.Func.t -> t
val var_home : t -> Liveoak_ir.Loir.var -> home
val temp_home : t -> Liveoak_ir.Loir.temp -> home
val offset : home -> int
val ty : home -> Liveoak_ir.Loir.ty
val size : t -> int
val shadow_base : t -> int option
val root_count : t -> int
val return_home : t -> home option
