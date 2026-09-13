(* The model of what the back end emits, knowing nothing of LO. Each part
   prints itself in LLVM's wasm32 assembly syntax. *)

module Signature = struct
  type t = { params : int; results : int }

  let i32s count = String.concat ", " (List.init count (fun _ -> "i32"))

  let to_string { params; results } =
    Printf.sprintf "(%s) -> (%s)" (i32s params) (i32s results)
end

module Instr = struct
  type result = Unit | I32

  type t =
    | Const of int32
    | Address of string
    | Add
    | Sub
    | Mul
    | Div_s
    | Rem_s
    | Div_u
    | Rem_u
    | And
    | Or
    | Eqz
    | Eq
    | Lt_s
    | Gt_s
    | Load of int
    | Store of int
    | Store8 of int
    | Local_get of int
    | Local_set of int
    | Local_tee of int
    | Global_get of string
    | Global_set of string
    | Call of string
    | Call_indirect of Signature.t
    | Block of result * t list
    | Loop of t list
    | If of result * t list * t list
    | Br of int
    | Br_if of int
    | Unreachable

  let int n = Const (Int32.of_int n)
  let typed keyword = function Unit -> keyword | I32 -> keyword ^ " i32"

  let rec to_lines instrs = List.concat_map line instrs

  and line = function
    | Const n -> [ "i32.const " ^ Int32.to_string n ]
    | Address symbol -> [ "i32.const " ^ symbol ]
    | Add -> [ "i32.add" ]
    | Sub -> [ "i32.sub" ]
    | Mul -> [ "i32.mul" ]
    | Div_s -> [ "i32.div_s" ]
    | Rem_s -> [ "i32.rem_s" ]
    | Div_u -> [ "i32.div_u" ]
    | Rem_u -> [ "i32.rem_u" ]
    | And -> [ "i32.and" ]
    | Or -> [ "i32.or" ]
    | Eqz -> [ "i32.eqz" ]
    | Eq -> [ "i32.eq" ]
    | Lt_s -> [ "i32.lt_s" ]
    | Gt_s -> [ "i32.gt_s" ]
    | Load offset -> [ "i32.load " ^ Int.to_string offset ]
    | Store offset -> [ "i32.store " ^ Int.to_string offset ]
    | Store8 offset -> [ "i32.store8 " ^ Int.to_string offset ]
    | Local_get i -> [ "local.get " ^ Int.to_string i ]
    | Local_set i -> [ "local.set " ^ Int.to_string i ]
    | Local_tee i -> [ "local.tee " ^ Int.to_string i ]
    | Global_get g -> [ "global.get " ^ g ]
    | Global_set g -> [ "global.set " ^ g ]
    | Call symbol -> [ "call " ^ symbol ]
    | Call_indirect signature ->
        [ "call_indirect " ^ Signature.to_string signature ]
    | Block (result, body) ->
        (typed "block" result :: to_lines body) @ [ "end_block" ]
    | Loop body -> ("loop" :: to_lines body) @ [ "end_loop" ]
    | If (result, yes, no) ->
        (typed "if" result :: to_lines yes)
        @ (if no = [] then [] else "else" :: to_lines no)
        @ [ "end_if" ]
    | Br depth -> [ "br " ^ Int.to_string depth ]
    | Br_if depth -> [ "br_if " ^ Int.to_string depth ]
    | Unreachable -> [ "unreachable" ]
end

module Func = struct
  type t = {
    symbol : string;
    signature : Signature.t;
    locals : int;
    body : Instr.t list;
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
      @ List.map
          (fun l -> "  " ^ l)
          (locals @ Instr.to_lines body @ [ "end_function" ])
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
