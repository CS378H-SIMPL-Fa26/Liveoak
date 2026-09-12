(* The declaration pre-scan: every class is known before any body is
   emitted, so a call can find its vtable slot and a `new` its String
   fields. *)

module T = Liveoak_sema.Typed_ast

type t = T.Class.t list

let find (classes : t) name =
  List.find (fun (c : T.Class.t) -> c.name = name) classes

(* Vtable slots follow declaration order. *)
let slot classes (target : T.Method_ref.t) =
  let rec index i = function
    | [] -> invalid_arg ("Classes.slot: " ^ target.name)
    | (m : T.Method.t) :: rest ->
        if m.target.name = target.name then i else index (i + 1) rest
  in
  index 0 (find classes target.owner).methods

let string_fields classes name =
  List.filter (fun (f : T.Field.t) -> f.ty = TString) (find classes name).fields

let instance_size (c : T.Class.t) =
  Abi.header_size
  + (4 * List.length c.fields)
  + if c.name = "Output" then 4 else 0
