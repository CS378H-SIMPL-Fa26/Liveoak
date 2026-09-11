(** The settings of one run, filled in from the flags in cli.ml. *)

type t = {
  tests_dir : string;
  out_dir : string;
  contract : string;  (** the grading contract, absolute; see [Contract] *)
  modes : Job.Mode.t list;
  levels : Lo_testcase.Level.t list option;  (** [None] means every level *)
  jobs : int;  (** children in flight at once *)
  timeout : float;  (** seconds per invocation *)
  verbose : bool;
  no_tui : bool;
  skip_build : bool;  (** do not run [lo-build] first *)
}
[@@deriving sexp]

val validate : t -> unit
(** The test directory and the contract must exist; report what is missing to
    stderr and exit 2. What the contract needs on PATH is its own affair. *)
