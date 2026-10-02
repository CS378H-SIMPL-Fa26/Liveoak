(** The settings of one run, from the flags in cli.ml. Tools come from PATH. *)

type t = {
  tests_dir : string;
  out_dir : string;
  runtime_lib : string;  (** wasm32 liblo_runtime.a *)
  native_runtime_lib : string;  (** native liblo_runtime.a *)
  modes : Mode.t list;
  levels : Lo_testcase.Level.t list option;  (** [None]: every level *)
  jobs : int;
  timeout : float;  (** seconds per step *)
  verbose : bool;
  no_tui : bool;
}
[@@deriving sexp]

val validate : t -> unit
(** Reports every missing directory, archive or tool to stderr and exits 2. *)
