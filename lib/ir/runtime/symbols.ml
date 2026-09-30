module T = Liveoak_sema.Typed_ast

let method_ (m : T.Method_ref.t) = Printf.sprintf "lo.user.%s.%s" m.owner m.name

let constructor (c : T.Constructor_ref.t) =
  Printf.sprintf "lo.ctor.%s.%d" c.owner (List.length c.params)

let start = "lo.start"
