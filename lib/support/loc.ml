type t = int (* 1-based; 0 = dummy *)

let dummy : t = 0
let of_line (line : int) : t = line
let pp (ppf : Format.formatter) (l : t) : unit = Format.pp_print_int ppf l
