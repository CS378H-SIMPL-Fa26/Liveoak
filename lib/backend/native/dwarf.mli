type variable = {
  name : string;
  ty : Liveoak_frontend.Ty.t;
  line : int;
  parameter : bool;
  artificial : bool;
}

type procedure = {
  name : string;
  linkage : string;
  line : int;
  ret : Liveoak_frontend.Ty.t;
  variables : variable list;
}

type source

val source : Liveoak_ir.Dast.t -> Liveoak_ir.Layout.t -> source
val procedure : source -> string -> procedure option
val begin_line_table : Buffer.t -> unit
val end_label : int -> string

type function_info = {
  procedure : procedure;
  ordinal : int;
  locations : (variable * int) list;
}

val emit :
  Buffer.t ->
  file:string ->
  directory:string ->
  source ->
  function_info list ->
  unit
