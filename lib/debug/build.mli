(** The compilation unit that describes a LOIR program: its classes as types,
    and every source function and the entry as subprograms. *)

type location =
  | Frame_offset of int  (** Bytes from the frame base, the CFA. *)

type target = {
  address_size : Encode.address_size;
  field_offset : int -> int;
      (** Where the field at this index of a class's effective fields sits, from
          the start of the object. *)
  instance_size : int -> int;
      (** The bytes of an object with this many fields. *)
}

type global = {
  name : string;
  class_name : string;  (** It holds a reference to an object of this class. *)
  cell : string;  (** A label on the word that holds the reference. *)
}
(** A pre-bound name: [in], [out] or [err]. *)

type func = {
  func : Liveoak_ir.Loir.Func.t;
  until : string;  (** A label just past the function's code. *)
  locate : Liveoak_ir.Loir.var -> location;
      (** Where each of the source's variables lives, for the whole function. *)
}

val unit :
  target ->
  producer:string ->
  file:string ->
  directory:string ->
  code:string * string ->
  entry:string * string ->
  globals:global list ->
  Liveoak_ir.Loir.Class.t list ->
  func list ->
  Die.t
