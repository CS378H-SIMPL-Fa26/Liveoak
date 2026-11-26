type id = string
type op = Call_frame_cfa | Fbreg of int | Addr of string

type value =
  | String of string
  | Data1 of int
  | Udata of int
  | Flag of bool
  | Addr of string
  | Length of { from : string; until : string }
  | Section_offset of string
  | Ref of id
  | Location of op list

type t = {
  tag : Dw.Tag.t;
  id : id option;
  attributes : (Dw.At.t * value) list;
  children : t list;
}

let make ?id ?(children = []) tag attributes = { tag; id; attributes; children }

let form : value -> Dw.Form.t = function
  | String _ -> String
  | Data1 _ -> Data1
  | Udata _ -> Udata
  | Flag _ -> Flag
  | Addr _ -> Addr
  | Length _ -> Data4
  | Section_offset _ -> Sec_offset
  | Ref _ -> Ref4
  | Location _ -> Exprloc

let rec sleb128 value =
  let byte = value land 0x7f and rest = value asr 7 in
  let sign = byte land 0x40 <> 0 in
  if (rest = 0 && not sign) || (rest = -1 && sign) then [ byte ]
  else (byte lor 0x80) :: sleb128 rest

type piece = Byte of int | Address of string

let location ops =
  let bytes = List.map (fun byte -> Byte byte) in
  List.concat_map
    (function
      | Call_frame_cfa -> bytes [ Dw.Op.call_frame_cfa ]
      | Fbreg offset -> bytes (Dw.Op.fbreg :: sleb128 offset)
      | Addr symbol -> [ Byte Dw.Op.addr; Address symbol ])
    ops
