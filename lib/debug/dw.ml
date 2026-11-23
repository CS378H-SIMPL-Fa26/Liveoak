module Tag = struct
  type t =
    | Compile_unit
    | Base_type
    | Class_type
    | Pointer_type
    | Member
    | Inheritance
    | Subprogram
    | Variable
    | Formal_parameter

  let code = function
    | Compile_unit -> 0x11
    | Base_type -> 0x24
    | Class_type -> 0x2
    | Pointer_type -> 0xf
    | Member -> 0xd
    | Inheritance -> 0x1c
    | Subprogram -> 0x2e
    | Variable -> 0x34
    | Formal_parameter -> 0x5
end

module At = struct
  type t =
    | Name
    | Producer
    | Comp_dir
    | Stmt_list
    | Byte_size
    | Encoding
    | Type
    | Data_member_location
    | Linkage_name
    | Decl_file
    | Decl_line
    | Low_pc
    | High_pc
    | Frame_base
    | Location
    | Artificial

  let code = function
    | Name -> 0x3
    | Producer -> 0x25
    | Comp_dir -> 0x1b
    | Stmt_list -> 0x10
    | Byte_size -> 0xb
    | Encoding -> 0x3e
    | Type -> 0x49
    | Data_member_location -> 0x38
    | Linkage_name -> 0x6e
    | Decl_file -> 0x3a
    | Decl_line -> 0x3b
    | Low_pc -> 0x11
    | High_pc -> 0x12
    | Frame_base -> 0x40
    | Location -> 0x2
    | Artificial -> 0x34
end

module Form = struct
  type t =
    | String
    | Sec_offset
    | Udata
    | Data1
    | Ref4
    | Addr
    | Data4
    | Exprloc
    | Flag

  let code = function
    | String -> 0x8
    | Sec_offset -> 0x17
    | Udata -> 0xf
    | Data1 -> 0xb
    | Ref4 -> 0x13
    | Addr -> 0x1
    | Data4 -> 0x6
    | Exprloc -> 0x18
    | Flag -> 0xc
end
