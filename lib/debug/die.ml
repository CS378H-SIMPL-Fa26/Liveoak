type expression = Frame_offset of int | Call_frame_cfa
type address_range = { first : string; last : string }

type value =
  | String of string
  | Sec_offset of string
  | Udata of int
  | Data1 of int
  | Ref of string
  | Address of string
  | Delta of { first : string; last : string }
  | Expr of expression
  | Location_list of address_range list * expression
  | Flag of bool

type t = {
  tag : Dw.Tag.t;
  label : string option;
  attributes : (Dw.At.t * value) list;
  children : t list;
}

let make ?label ?(children = []) tag attributes =
  { tag; label; attributes; children }

let form : value -> Dw.Form.t = function
  | String _ -> String
  | Sec_offset _ | Location_list _ -> Sec_offset
  | Udata _ -> Udata
  | Data1 _ -> Data1
  | Ref _ -> Ref4
  | Address _ -> Addr
  | Delta _ -> Data4
  | Expr _ -> Exprloc
  | Flag _ -> Flag

type shape = {
  tag : Dw.Tag.t;
  children : bool;
  attributes : (Dw.At.t * Dw.Form.t) list;
}

let shape (entry : t) =
  {
    tag = entry.tag;
    children = entry.children <> [];
    attributes =
      List.map (fun (name, value) -> (name, form value)) entry.attributes;
  }
