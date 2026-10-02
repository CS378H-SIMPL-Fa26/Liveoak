(* Paths and tunables shared across modules. Names that belong to a format
   (the suite's layout, header keys, step names) live with the code that
   reads them. Everything here is exported: there is no interface file. *)

(* relative to the current directory *)
let default_out_dir = "test-outputs"

(* The toolchain, assumed on PATH, and the P1 handout's link line. *)
let compiler = "liveoakc"
let wasm_ld = "wasm-ld"
let wasmrun = "wasmrun"
let cc = "cc"
let wasm_ld_flags = [ "--no-entry"; "--export=lo_entry"; "--allow-undefined" ]

(* The runtime, as p1-grading-contract.sh sees it: the vendored crate under
   the repository root, whose release archive lo-build produces, unless
   LO_RUNTIME_LIB names another archive outright. *)
let default_runtime_dir = "runtime"

let runtime_lib_relative =
  "rust/target/wasm32-unknown-unknown/release/liblo_runtime.a"

let runtime_lib_env = "LO_RUNTIME_LIB"

let native_runtime_lib_relative = "rust/target/release/liblo_runtime.a"
let native_runtime_lib_env = "LO_NATIVE_RUNTIME_LIB"

(* children in flight at once; OCaml 4.13 has no portable core count *)
let default_jobs = 4

(* the output directory *)
let run_file = "run.sexp"
let summary_file = "summary.txt"
let failures_file = "failures.txt"
let test_file = "test.sexp"
let result_extension = ".result.sexp"
let input_copy = "input.txt"
let expected_out_copy = "expected.out"
let object_extension = ".o"
let wasm_extension = ".wasm"
let native_extension = ".native"

(* seconds: between scheduler rounds without the live view, between
   live-view redraws, and how long the final frame stays up *)
let poll_interval = 0.03
let tui_tick = 0.05

(* live view and report layout: the label column, then the name, then one
   cell per mode holding a glyph, the seconds and a gutter (the widest mode
   name, interpret, is nine columns) *)
let label_width = 10
let cell_width = 12

let spinner = [| "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧"; "⠇"; "⠏" |]
