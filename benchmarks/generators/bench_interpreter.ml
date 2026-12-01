open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Liveoak_ir

let now_ns () =
  let clock = Core.Or_error.ok_exn Core_unix.Clock.gettime in
  Core.Int63.to_int64 (clock Core_unix.Clock.Monotonic)

let () =
  let source = In_channel.with_open_bin Sys.argv.(1) In_channel.input_all in
  let warmups = int_of_string Sys.argv.(2) in
  let samples = int_of_string Sys.argv.(3) in
  let pass p = Pass.apply Pass.default_ctx p in
  let _, layout =
    Lexer.of_string ~level:Level.Lo5 source |> pass Parser.pass
    |> pass Wellformed.pass |> pass Inherit.pass |> pass Resolve.pass
    |> pass Typecheck.pass |> pass Entrypoint.pass |> pass Desugar.pass
    |> pass Layout.pass
  in
  let run () =
    match Liveoak_interp.Interpreter.run layout with
    | Ok checksum -> checksum
    | Error { message; exit_code } ->
        prerr_endline message;
        exit exit_code
  in
  for _ = 1 to warmups do
    ignore (run ())
  done;
  for _ = 1 to samples do
    let start = now_ns () in
    let checksum = run () in
    let elapsed = Int64.sub (now_ns ()) start in
    Printf.printf "{\"ns\":%Ld,\"checksum\":%ld}\n%!" elapsed checksum
  done
