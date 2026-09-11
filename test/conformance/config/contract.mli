(** The P1 grading contract: a bash file defining [lo-build], [lo-check],
    [lo-compile] and [lo-wasmrun], which is how the grader drives a submission.
    The runner drives it the same way, and assumes what the contract assumes:
    sourcing it puts the toolchain on PATH. A contract is its absolute path. *)

val build : string -> log:string -> (unit, string) Stdlib.result
(** Sources the contract and runs [lo-build], writing its output to [log]. On
    failure the error carries the log's last lines. *)

val invocation : string -> string -> string list -> string list
(** [invocation contract Constants.lo_check [src]]: the command line that
    sources the contract and calls the function with those arguments. *)
