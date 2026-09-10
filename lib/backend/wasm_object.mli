(** Internal representation and encoder for relocatable WebAssembly objects. *)

type value_type = I32
type label = int

type instruction =
  | Unreachable
  | Nop
  | Block of label * instruction list
  | Loop of label * instruction list
  | If of value_type option * instruction list * instruction list
  | Br of label
  | Br_if of label
  | Return
  | Call of string
  | Data_address of string
      (** Address of pooled immutable bytes. Emits a relocated [i32.const]; does
          not allocate an object or append a terminator. *)
  | Local_get of int
  | Local_set of int
  | I32_const of int32
  | I32_eqz
  | I32_eq
  | I32_lt_s
  | I32_gt_s
  | I32_add
  | I32_sub
  | I32_mul
  | I32_div_s
  | I32_rem_s
  | I32_and
  | I32_or

type func = {
  name : string;
  parameter_count : int;
  local_count : int;
  result_count : int;
  body : instruction list;
}

type import = {
  import_name : string;
  import_parameters : int;
  import_results : int;
}

val encode : imports:import list -> func list -> bytes
