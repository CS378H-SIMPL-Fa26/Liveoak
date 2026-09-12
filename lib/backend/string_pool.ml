(* The literal bytes a program refers to: string literals, method names for
   the null-receiver abort, and the words `err` prints. Each distinct string
   is emitted once. *)

module String_map = Map.Make (String)

type literal = { label : string; byte_length : int }
type t = literal String_map.t ref

let create () = ref String_map.empty

let add strings bytes =
  match String_map.find_opt bytes !strings with
  | Some literal -> literal
  | None ->
      let literal =
        {
          label = ".L.str." ^ Int.to_string (String_map.cardinal !strings);
          byte_length = String.length bytes;
        }
      in
      strings := String_map.add bytes literal !strings;
      literal

(* Push the literal's address and byte length. *)
let push strings bytes =
  let { label; byte_length } = add strings bytes in
  Asm.const label ^ Asm.int byte_length

let data strings =
  String_map.bindings !strings
  |> List.map (fun (bytes, { label; byte_length }) ->
      (* Numeric bytes preserve UTF-8 and NUL without assembly escaping. *)
      Asm.data_block ~section:"rodata" label ~size:byte_length
        (List.init byte_length (fun i ->
             ".int8 " ^ Int.to_string (Char.code bytes.[i]))))
  |> String.concat ""
