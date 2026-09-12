type section = Rodata | Data

type datum =
  | Int32 of int
  | Address of string
  | Byte of int
  | Bytes of string
  | Ascii of string

type t = { symbol : string; section : section; contents : datum list }

let datum_size = function
  | Int32 _ | Address _ -> 4
  | Byte _ -> 1
  | Bytes s | Ascii s -> String.length s

let size { contents; _ } =
  List.fold_left (fun n d -> n + datum_size d) 0 contents

let lines = function
  | Int32 n -> [ ".int32 " ^ Int.to_string n ]
  | Address symbol -> [ ".int32 " ^ symbol ]
  | Byte b -> [ ".int8 " ^ Int.to_string b ]
  | Bytes s ->
      List.init (String.length s) (fun i ->
          ".int8 " ^ Int.to_string (Char.code s.[i]))
  | Ascii s -> [ Printf.sprintf ".ascii %S" s ]

let to_string ({ symbol; section; contents } as data) =
  let section = match section with Rodata -> "rodata" | Data -> "data" in
  String.concat "\n"
    ([
       "";
       Printf.sprintf ".section .%s.%s,\"\",@" section symbol;
       ".p2align 2";
       ".type " ^ symbol ^ ",@object";
       symbol ^ ":";
     ]
    @ List.map (fun l -> "  " ^ l) (List.concat_map lines contents)
    @ [ Printf.sprintf ".size %s, %d" symbol (size data); "" ])
