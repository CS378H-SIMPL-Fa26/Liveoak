type t = { code : Error_code.t; loc : Loc.t option; msg : string }

exception Error of t

let errorf :
    code:Error_code.t ->
    ?loc:Loc.t ->
    ('a, Format.formatter, unit, 'b) format4 ->
    'a =
 fun ~code ?loc fmt ->
  Format.kasprintf (fun msg -> raise (Error { code; loc; msg })) fmt

let pp ~(file : string) (ppf : Format.formatter) ({ code; loc; msg } : t) : unit
    =
  let code = Error_code.to_string code in
  match loc with
  | Some l -> Format.fprintf ppf "%s:%d: error[%s]: %s" file l code msg
  | None -> Format.fprintf ppf "%s: error[%s]: %s" file code msg

let protect (f : unit -> 'a) : ('a, t) result =
  match f () with v -> Ok v | exception Error d -> Result.Error d
