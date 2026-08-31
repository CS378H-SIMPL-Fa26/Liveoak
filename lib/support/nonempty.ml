(* Nonempty lists, used wherever the grammar demands a `+` closure
   (e.g. Block's Stmt+), so emptiness is unrepresentable. *)
type 'a t = ( :: ) of 'a * 'a list

let hd (x :: _ : 'a t) : 'a = x
let to_list (x :: xs : 'a t) : 'a list = List.cons x xs
let length (_ :: xs : 'a t) : int = 1 + List.length xs
let map (f : 'a -> 'b) (x :: xs : 'a t) : 'b t = f x :: List.map f xs

let iter (f : 'a -> unit) (x :: xs : 'a t) : unit =
  f x;
  List.iter f xs
