type t = { message : string; exit_code : int }

let negative_string_repeat count =
  {
    message = Printf.sprintf "lo_string_repeat: negative count %ld" count;
    exit_code = 120;
  }

let out_of_memory = { message = "lo_alloc: out of memory"; exit_code = 137 }
