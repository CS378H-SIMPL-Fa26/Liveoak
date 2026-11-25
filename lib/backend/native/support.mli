val method_names : Mir.func list -> string list
(** Static objects and executable adapters required by the native runtime. *)

val emit_data : Buffer.t -> Liveoak_ir.Loir.t -> string list -> unit

val globals : (string * string * int) list
(** The pre-bound objects: name, class and output stream. *)

val emit_global_cells : Buffer.t -> unit
(** A word per pre-bound object holding its address, for the debug unit. *)

val emit_text : Buffer.t -> unit

val emit_entry : unwind:bool -> Buffer.t -> unit
(** The C [main]. With [unwind], its unwind rules too. *)
