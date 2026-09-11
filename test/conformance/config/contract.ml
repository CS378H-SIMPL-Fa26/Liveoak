open Core

(* bash -c 'source "$0" && lo-check "$@"' <contract> <args>: the contract is
   $0 and the arguments arrive unchanged, so nothing is re-quoted. *)
let invocation (contract : string) (func : string) (args : string list) :
    string list =
  [ "bash"; "-c"; sprintf "source \"$0\" && %s \"$@\"" func; contract ] @ args

let build (contract : string) ~(log : string) : (unit, string) Stdlib.result =
  let script = sprintf "source \"$0\" && %s" Constants.lo_build in
  let command =
    sprintf "bash -c %s %s > %s 2>&1" (Filename.quote script)
      (Filename.quote contract) (Filename.quote log)
  in
  match Core_unix.system command with
  | Ok () -> Ok ()
  | Error _ ->
      let lines = String.split_lines (In_channel.read_all log) in
      let tail = List.drop lines (Int.max 0 (List.length lines - 20)) in
      Error (String.concat ~sep:"\n" tail)
