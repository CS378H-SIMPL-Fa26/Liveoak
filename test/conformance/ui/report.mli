(** The plain-text table and summary: one line per test, one column per mode. *)

val by_test : Job_handle.t list -> (Lo_testcase.t * Job_handle.t list) list
val count : Job_handle.t list -> f:(Verdict.t -> bool) -> int
val summary : Job_handle.t list -> string
(** The modes of a test that did not pass, with their reasons; empty when
    none did. *)
type layout = { name_width : int; reason_width : int }

val layout : width:int option -> modes:int -> longest_name:int -> layout
(** Column widths for a terminal [width] columns wide, or unlimited. *)

val name_column : int
val cells_column : layout -> int
(** Where the name column and the first mode's cell start; each further mode
    starts [Constants.cell_width] later. *)

val columns : string -> int
val fit : string -> int -> string
(** [fit s width] is [s] cut to [width] columns, ending in an ellipsis if cut. *)

val pad : string -> int -> string

val render : colour:bool -> width:int option -> Config.t -> Scheduler.t -> string
val failures : Config.t -> Scheduler.t -> string list
