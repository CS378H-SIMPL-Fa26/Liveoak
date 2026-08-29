(** Compiler passes, applied explicitly in the driver with [apply], which also
    handles --dump-after / --stop-after. *)

type dump = No_dump | All | Only of string Nonempty.t

type ctx = {
  dump : dump;
  dump_on_error : bool;  (** dump a failing pass's INPUT to stderr *)
  stop_after : string option;
  ppf : Format.formatter;
      (** where successful-pass dumps go. Dumps are diagnostics, so they default
          to stderr; stdout is reserved for the compilation artifact. *)
}

val default_ctx : ctx

type ('a, 'b) t

exception Stop
(** Raised by [apply] when --stop-after fires. *)

val make :
  name:string ->
  sentinel:Error_code.t ->
  ?pp:(Format.formatter -> 'b -> unit) ->
  ?pp_in:(Format.formatter -> 'a -> unit) ->
  ('a -> 'b) ->
  ('a, 'b) t

val should_dump : dump -> string -> bool
val apply : ctx -> ('a, 'b) t -> 'a -> 'b
