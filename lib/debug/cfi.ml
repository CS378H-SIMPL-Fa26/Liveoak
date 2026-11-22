type 'reg frame = {
  register_name : 'reg -> string;
  stack_pointer : 'reg;
  frame_pointer : 'reg;
  word_size : int;
}

type state = Entry | Frame_pointer_saved | Frame_established

let line b fmt = Printf.ksprintf (fun s -> Buffer.add_string b (s ^ "\n")) fmt
let start b = line b ".cfi_startproc"
let finish b = line b ".cfi_endproc"

let define_cfa b frame register offset =
  line b ".cfi_def_cfa %s, %d" (frame.register_name register) offset

let save b frame register ~cfa_offset =
  line b ".cfi_offset %s, %d" (frame.register_name register) cfa_offset

let restore b frame register =
  line b ".cfi_restore %s" (frame.register_name register)

let state b frame = function
  | Entry ->
      define_cfa b frame frame.stack_pointer frame.word_size;
      restore b frame frame.frame_pointer
  | Frame_pointer_saved ->
      define_cfa b frame frame.stack_pointer (2 * frame.word_size);
      save b frame frame.frame_pointer ~cfa_offset:(-2 * frame.word_size)
  | Frame_established ->
      define_cfa b frame frame.frame_pointer (2 * frame.word_size);
      save b frame frame.frame_pointer ~cfa_offset:(-2 * frame.word_size)
