type object_ = { class_name : string; fields : t array }
and output = Stdout | Stderr

(* The state alone holds the generator's frame: [Fresh] through the unstarted
   body, [Suspended] through the continuation of the yield it stopped at, which
   is resumed at most once. [Running] and [Done] release it. *)
and generator = {
  mutable state : generator_state;
  input_default : t;
  output_default : t;
}

and generator_state =
  | Fresh of (unit -> unit)
  | Suspended of (t, t) Effect.Deep.continuation
  | Running
  | Done

and t =
  | Int of int32
  | Bool of bool
  | String of string
  | Object of object_
  | Generator of generator
  | Null
  | Input
  | Output of output

let default_int = Int 0l
let default_bool = Bool false
let default_string = String ""

let expect_object = function
  | Object o -> Ok o
  | _ -> Error "expected an object value"

let expect_int = function Int n -> Ok n | _ -> Error "expected an int value"
let expect_bool = function Bool b -> Ok b | _ -> Error "expected a bool value"

let expect_string = function
  | String s -> Ok s
  | _ -> Error "expected a String value"
