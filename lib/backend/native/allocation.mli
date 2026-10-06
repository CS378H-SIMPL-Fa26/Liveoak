(** Whole-function locations, independent of stack layout. *)

module Vreg = Liveoak_ir.Loir_liveness.Vreg

type location = Register of Register.t | Stack
type t

val spill_everything : Liveoak_ir.Loir.Func.t -> t
val location : t -> Vreg.t -> location
val type_of_vreg : t -> Vreg.t -> Liveoak_ir.Loir.ty

val registers : Register.t list
(** Scalar and pointer allocation pool; excludes emitter scratch registers. *)

val assign : t -> Vreg.t -> Register.t -> t
(** Rejects unknown virtual registers, unsupported types, and registers outside
    the pool. *)

val spill : t -> Vreg.t -> t

val virtual_registers : t -> (Vreg.t * Liveoak_ir.Loir.ty) list
(** In [Vreg.compare] order. *)

val used_callee_saved : t -> Register.t list
(** Unique assigned registers, in ABI order. *)

val validate : t -> Liveoak_ir.Loir.Func.t -> unit
(** Rejects mismatched declarations. Interference remains the allocator's
    responsibility. *)
