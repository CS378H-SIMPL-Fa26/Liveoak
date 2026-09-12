type t = {
  symbol : string;
  signature : Signature.t;
  locals : int;
  body : Instr.t list;
}

let to_string { symbol; signature; locals; body } =
  let locals =
    if locals = 0 then []
    else [ ".local " ^ String.concat ", " (List.init locals (fun _ -> "i32")) ]
  in
  String.concat "\n"
    ([
       "";
       Printf.sprintf ".section .text.%s,\"\",@" symbol;
       ".globl " ^ symbol;
       ".type " ^ symbol ^ ",@function";
       symbol ^ ":";
       "  .functype " ^ symbol ^ " " ^ Signature.to_string signature;
     ]
    @ List.map
        (fun l -> "  " ^ l)
        (locals @ Instr.to_lines body @ [ "end_function" ])
    @ [ "" ])
