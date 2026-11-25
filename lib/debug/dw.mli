module Tag : sig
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

  val code : t -> int
end

module At : sig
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

  val code : t -> int
end

module Form : sig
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

  val code : t -> int
end

(** Location operators. *)
module Op : sig
  val addr : int
  val fbreg : int
  val call_frame_cfa : int
end

(** Base type encodings. *)
module Ate : sig
  val boolean : int
  val signed : int
end

val lang_c99 : int
val ut_compile : int
val version : int
