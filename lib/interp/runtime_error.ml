type t = { message : string; exit_code : int }

let negative_string_repeat count =
  {
    message = Printf.sprintf "lo_string_repeat: negative count %ld" count;
    exit_code = 120;
  }

let out_of_memory = { message = "lo_alloc: out of memory"; exit_code = 137 }

let null_receiver name =
  {
    message = Printf.sprintf "lo_abort_null_receiver: cannot dispatch %s" name;
    exit_code = 102;
  }

let cast_failure ~runtime_class ~target_class =
  {
    message =
      Printf.sprintf "lo_cast_check: cannot cast %s to %s" runtime_class
        target_class;
    exit_code = 101;
  }

let read_int_eof = { message = "lo_read_int: end of input"; exit_code = 111 }

let read_int_malformed =
  { message = "lo_read_int: malformed token"; exit_code = 110 }

let read_bool_invalid =
  { message = "lo_read_bool: invalid token"; exit_code = 112 }

let generator_exhausted =
  { message = "generator is exhausted"; exit_code = 103 }

let generator_running =
  { message = "generator is already running"; exit_code = 104 }

let generator_fresh_send =
  { message = "cannot send to an unstarted generator"; exit_code = 105 }
