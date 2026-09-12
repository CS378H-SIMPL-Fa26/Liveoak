(** The pre-bound names: [in], [out] and [err] are static objects outside the
    collected heap, instances of the preamble classes. [err] reaches stderr
    through the host import, which takes bytes, so it brings its own integer
    formatter. *)

open Liveoak_wasm

val declarations : Decl.t list
val helpers : Func.t list
val data : Data.t list
