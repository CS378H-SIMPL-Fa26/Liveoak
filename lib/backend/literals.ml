open Liveoak_wasm
module String_map = Map.Make (String)

type t = string String_map.t ref

let create () = ref String_map.empty

let label pool bytes =
  match String_map.find_opt bytes !pool with
  | Some label -> label
  | None ->
      let label = ".L.str." ^ Int.to_string (String_map.cardinal !pool) in
      pool := String_map.add bytes label !pool;
      label

let push pool bytes =
  [ Instr.Address (label pool bytes); Instr.int (String.length bytes) ]

let data pool =
  List.map
    (fun (bytes, symbol) ->
      { Data.symbol; section = Rodata; contents = [ Bytes bytes ] })
    (String_map.bindings !pool)
