(** Whole-program call sites and their possible targets. *)

module Function_set : Set.S with type elt = Loir.symbol
module Function_map : Map.S with type key = Loir.symbol

type target =
  | Internal of Loir.symbol
  | Runtime of Loir.symbol
  | Intrinsic of Loir.Method_ref.t

module Target_set : Set.S with type elt = target

type call_kind =
  | Direct
  | Virtual
  | Indirect
      (** Through an address no vtable gave, such as a generator's resume
          function: any function whose address the program takes. *)
  | Runtime_call
  | Write_barrier
  | Abort_call
  | Null_abort

type program_point = {
  function_name : Loir.symbol;
  block : Loir.label;
  instruction_index : int;
}

type callsite = {
  point : program_point;
  kind : call_kind;
  targets : Target_set.t;
  may_gc : bool;
  returns : bool;
}

type t

val build : Loir.t -> t
val entry : t -> Loir.symbol option
val callsites : t -> callsite list
val callsites_from : t -> Loir.symbol -> callsite list
val callsites_to : t -> target -> callsite list

val successors : t -> Loir.symbol -> Function_set.t
(** Internal functions possibly called directly or virtually by the function. *)

val reachable_functions : t -> Function_set.t
(** Internal functions reachable from [lo.start]. Empty when it is absent. *)

val pp_target : Format.formatter -> target -> unit
val pp : Format.formatter -> t -> unit
