type t = int (* 1-based; 0 = dummy *)

let dummy : t = 0
let of_line (line : int) : t = line
let line (l : t) : int = l
let pp (ppf : Format.formatter) (l : t) : unit = Format.pp_print_int ppf l
