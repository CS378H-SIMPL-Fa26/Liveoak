(* Paths and tunables shared across modules. Names that belong to a format
   (the suite's layout, header keys, step names) live with the code that
   reads them. Everything here is exported: there is no interface file. *)

(* relative to the current directory *)
let default_out_dir = "test-outputs"
let default_contract = "p1-grading-contract.sh"

(* The P1 grading contract's functions. Sourcing the contract is assumed
   to put everything they need (the compiler, wasm-ld, wasmrun) on PATH. *)
let lo_build = "lo-build"
let lo_check = "lo-check"
let lo_compile = "lo-compile"
let lo_wasmrun = "lo-wasmrun"

(* children in flight at once; OCaml 4.13 has no portable core count *)
let default_jobs = 4

(* the output directory *)
let run_file = "run.sexp"
let build_log = "build.log"
let summary_file = "summary.txt"
let failures_file = "failures.txt"
let test_file = "test.sexp"
let result_extension = ".result.sexp"
let input_copy = "input.txt"
let expected_out_copy = "expected.out"
let stdout_extension = ".stdout"
let stderr_extension = ".stderr"
let wasm_extension = ".wasm"

(* seconds: between scheduler rounds without the live view, between
   live-view redraws, and how long the final frame stays up *)
let poll_interval = 0.03
let tui_tick = 0.05
let tui_linger = 0.3

(* live view and report layout *)
let name_width = 30
let reason_width = 70
let cell_width = 9

let spinner = [| "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧"; "⠇"; "⠏" |]
