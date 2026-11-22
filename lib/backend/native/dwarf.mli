module Debug = Liveoak_ir.Loir.Debug

val begin_line_table : Buffer.t -> unit
val end_label : int -> string

type function_info = {
  procedure : Debug.procedure;
  ordinal : int;
  locations : (Debug.variable * int) list;
}

val emit :
  Buffer.t ->
  file:string ->
  directory:string ->
  Debug.t ->
  function_info list ->
  unit
