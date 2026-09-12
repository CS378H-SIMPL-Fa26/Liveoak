type t = {
  declarations : Decl.t list;
  functions : Func.t list;
  data : Data.t list;
}

let to_string { declarations; functions; data } =
  String.concat "\n" (List.concat_map Decl.to_lines declarations)
  ^ "\n"
  ^ String.concat "" (List.map Func.to_string functions)
  ^ String.concat "" (List.map Data.to_string data)
