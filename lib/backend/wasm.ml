(* The model of what the back end emits, knowing nothing of LO. Each part
   prints itself in LLVM's wasm32 assembly syntax. *)

module Signature = struct
  type t = { params : int; results : int }

  let i32s count = String.concat ", " (List.init count (fun _ -> "i32"))

  let to_string { params; results } =
    Printf.sprintf "(%s) -> (%s)" (i32s params) (i32s results)
end

module Body = struct
  type t = string list

  let lines text =
    List.filter_map
      (fun line -> match String.trim line with "" -> None | line -> Some line)
      (String.split_on_char '\n' text)

  let typed keyword result = if result then keyword ^ " i32" else keyword

  let block ?(result = false) body =
    (typed "block" result :: body) @ [ "end_block" ]

  let loop body = ("loop" :: body) @ [ "end_loop" ]

  let if_ ?(result = false) yes no =
    (typed "if" result :: yes)
    @ (if no = [] then [] else "else" :: no)
    @ [ "end_if" ]
end

module Func = struct
  type t = {
    symbol : string;
    signature : Signature.t;
    locals : int;
    body : Body.t;
  }

  let to_string { symbol; signature; locals; body } =
    let locals =
      if locals = 0 then []
      else
        [ ".local " ^ String.concat ", " (List.init locals (fun _ -> "i32")) ]
    in
    String.concat "\n"
      ([
         "";
         Printf.sprintf ".section .text.%s,\"\",@" symbol;
         ".globl " ^ symbol;
         ".type " ^ symbol ^ ",@function";
         symbol ^ ":";
         "  .functype " ^ symbol ^ " " ^ Signature.to_string signature;
       ]
      @ List.map (fun l -> "  " ^ l) (locals @ body @ [ "end_function" ])
      @ [ "" ])
end

module Data = struct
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
end

module Decl = struct
  type t =
    | Functype of string * Signature.t
    | Import of {
        symbol : string;
        module_ : string;
        name : string;
        signature : Signature.t;
      }
    | Global of string

  let functype symbol signature =
    ".functype " ^ symbol ^ " " ^ Signature.to_string signature

  let to_lines = function
    | Functype (symbol, signature) -> [ functype symbol signature ]
    | Import { symbol; module_; name; signature } ->
        [
          functype symbol signature;
          Printf.sprintf ".import_module %s, %s" symbol module_;
          Printf.sprintf ".import_name %s, %s" symbol name;
        ]
    | Global name -> [ Printf.sprintf ".globaltype %s, i32" name ]
end

module Assembly = struct
  type t = {
    declarations : Decl.t list;
    functions : Func.t list;
    data : Data.t list;
  }

  let to_string { declarations; functions; data } =
    String.concat "\n" (List.concat_map Decl.to_lines declarations)
    ^ "\n"
    ^ String.concat "" (List.map Func.to_string functions)
    ^ String.concat "" (List.map Data.to_string data)
end
