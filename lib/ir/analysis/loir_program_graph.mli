(** The graph analyses attached to a complete LOIR program. *)

module Function_map : Map.S with type key = Loir.symbol

type error =
  | Duplicate_function of Loir.symbol
  | Missing_entry of Loir.symbol
  | Invalid_cfg of { function_name : Loir.symbol; error : Loir_cfg.error }

type t

val build : Loir.t -> (t, error list) result
val cfgs : t -> Loir_cfg.t Function_map.t
val find_cfg : t -> Loir.symbol -> Loir_cfg.t option
val call_graph : t -> Loir_call_graph.t
val pp_error : Format.formatter -> error -> unit
