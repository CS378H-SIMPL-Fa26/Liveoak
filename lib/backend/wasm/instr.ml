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
