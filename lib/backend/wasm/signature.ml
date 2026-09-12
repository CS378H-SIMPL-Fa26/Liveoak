type t = { params : int; results : int }

let i32s count = String.concat ", " (List.init count (fun _ -> "i32"))

let to_string { params; results } =
  Printf.sprintf "(%s) -> (%s)" (i32s params) (i32s results)
