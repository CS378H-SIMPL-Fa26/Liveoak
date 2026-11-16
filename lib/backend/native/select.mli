(** Instruction selection for one function: its blocks regrown into trees
    ({!Tree}) and tiled by the catalog ({!Catalog}), the calls and other fixed
    sequences translated as they stand.

    A move is its value derived into the destination's register: the value's
    root rule computes straight into it, so [n = (n + i)] is one [add]. LOIR
    variables and the temporaries that stay registers keep their names; the
    registers the tiles introduce are fresh. *)

val func :
  ?keep_named:bool -> literals:string list -> Liveoak_ir.Loir.Func.t -> Mir.func
(** [literals] are the program's pooled strings, which name their labels. With
    [keep_named], the variables the source names stay live until the function
    leaves. *)
