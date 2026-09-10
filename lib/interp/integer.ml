let add = Int32.add
let sub = Int32.sub
let mul = Int32.mul
let neg = Int32.neg (* [min_int] negates to [min_int]. *)

let div x y =
  match (x, y) with
  | _, 0l -> -1l
  | x, -1l when x = Int32.min_int -> Int32.min_int
  | x, y -> Int32.div x y (* truncates toward zero *)

let rem x y =
  match (x, y) with
  | x, 0l -> x
  | x, -1l when x = Int32.min_int -> 0l
  | x, y -> Int32.rem x y (* has the sign of the dividend *)
