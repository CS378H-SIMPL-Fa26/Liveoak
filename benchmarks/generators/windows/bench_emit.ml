open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Liveoak_ir
module Native = Liveoak_backend.Native
module Wasm = Liveoak_backend.Wasm

(* The release pipeline from bin/main.ml, with the two text outputs needed by
   the benchmark. The course CLI also links Unix-specific command libraries. *)
let emit backend file =
  let source = In_channel.with_open_bin file In_channel.input_all in
  let pass p = Pass.apply Pass.default_ctx p in
  let ir =
    Lexer.of_string ~level:Level.Lo5 source |> pass Parser.pass
    |> pass Wellformed.pass |> pass Inherit.pass |> pass Resolve.pass
    |> pass Typecheck.pass |> pass Entrypoint.pass |> pass Desugar.pass
    |> pass Layout.pass |> pass Loir_lower.pass |> pass Loir_generators.pass
  in
  match backend with
  | "native" -> ir |> pass Native.select_pass |> pass (Native.x86_pass None)
  | "wasm" -> ir |> Wasm.Emit.program |> Wasm.Assembly.to_string
  | _ -> invalid_arg "expected native or wasm"

let () =
  let file = Sys.argv.(2) in
  match Diag.protect (fun () -> emit Sys.argv.(1) file) with
  | Ok assembly -> print_string assembly
  | Error d ->
      Format.eprintf "%a@." (Diag.pp ~file) d;
      exit 1
