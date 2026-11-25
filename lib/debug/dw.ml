module Tag = struct
  type t =
    | Compile_unit
    | Base_type
    | Class_type
    | Pointer_type
    | Member
    | Inheritance
    | Subprogram
    | Formal_parameter
    | Variable

  let code = function
    | Class_type -> 0x02
    | Formal_parameter -> 0x05
    | Member -> 0x0d
    | Pointer_type -> 0x0f
    | Compile_unit -> 0x11
    | Inheritance -> 0x1c
    | Base_type -> 0x24
    | Subprogram -> 0x2e
    | Variable -> 0x34
end

module At = struct
  type t =
    | Location
    | Name
    | Byte_size
    | Stmt_list
    | Low_pc
    | High_pc
    | Language
    | Comp_dir
    | Producer
    | Artificial
    | Decl_file
    | Decl_line
    | Data_member_location
    | Encoding
    | External
    | Frame_base
    | Type

  let code = function
    | Location -> 0x02
    | Name -> 0x03
    | Byte_size -> 0x0b
    | Stmt_list -> 0x10
    | Low_pc -> 0x11
    | High_pc -> 0x12
    | Language -> 0x13
    | Comp_dir -> 0x1b
    | Producer -> 0x25
    | Artificial -> 0x34
    | Data_member_location -> 0x38
    | Decl_file -> 0x3a
    | Decl_line -> 0x3b
    | Encoding -> 0x3e
    | External -> 0x3f
    | Frame_base -> 0x40
    | Type -> 0x49
end

module Form = struct
  type t =
    | Addr
    | Data4
    | String
    | Data1
    | Flag
    | Udata
    | Ref4
    | Sec_offset
    | Exprloc

  let code = function
    | Addr -> 0x01
    | Data4 -> 0x06
    | String -> 0x08
    | Data1 -> 0x0b
    | Flag -> 0x0c
    | Udata -> 0x0f
    | Ref4 -> 0x13
    | Sec_offset -> 0x17
    | Exprloc -> 0x18
end

module Op = struct
  let addr = 0x03
  let fbreg = 0x91
  let call_frame_cfa = 0x9c
end

module Ate = struct
  let boolean = 0x02
  let signed = 0x05
end

let lang_c99 = 0x0c
let ut_compile = 0x01
let version = 5
