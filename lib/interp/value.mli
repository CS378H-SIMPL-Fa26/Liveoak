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

val default_int : t
val default_bool : t
val default_string : t
val expect_object : t -> (object_, string) result
val expect_int : t -> (int32, string) result
val expect_bool : t -> (bool, string) result
val expect_string : t -> (string, string) result
