(** A tree of debugging information entries, before encoding. *)

type id = string

type op =
  | Call_frame_cfa
  | Fbreg of int  (** The frame base plus this many bytes. *)
  | Addr of string  (** The address of this symbol or label. *)

type value =
  | String of string
  | Data1 of int
  | Udata of int
  | Flag of bool
  | Addr of string  (** The address of this symbol or label. *)
  | Length of { from : string; until : string }
      (** The bytes from one label to the next, as a [high_pc] counts them. *)
  | Section_offset of string  (** Where this label is in its debug section. *)
  | Ref of id
  | Location of op list

type t = {
  tag : Dw.Tag.t;
  id : id option;
  attributes : (Dw.At.t * value) list;
  children : t list;
}

val make : ?id:id -> ?children:t list -> Dw.Tag.t -> (Dw.At.t * value) list -> t

val form : value -> Dw.Form.t
(** Each value has one form, so an attribute's form follows from its value. *)

(** A location expression's encoding: bytes, and addresses the assembler fills
    in. *)
type piece = Byte of int | Address of string

val location : op list -> piece list
