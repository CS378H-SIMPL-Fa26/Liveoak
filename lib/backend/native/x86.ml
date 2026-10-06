open Register

let line b fmt = Printf.ksprintf (fun s -> Buffer.add_string b (s ^ "\n")) fmt

module Address = struct
  type t = Base of Register.t * int option | Rip of string

  let base r = Base (r, None)
  let base_disp r d = Base (r, Some d)
  let rip symbol = Rip symbol

  let to_string = function
    | Base (r, None) -> Printf.sprintf "[%s]" (Register.name W64 r)
    | Base (r, Some d) -> Printf.sprintf "[%s%+d]" (Register.name W64 r) d
    | Rip symbol -> Printf.sprintf "[rip+%s]" symbol
end

let memory width address =
  let size =
    match width with
    | W8 -> "BYTE"
    | W16 -> "WORD"
    | W32 -> "DWORD"
    | W64 -> "QWORD"
  in
  size ^ " PTR " ^ Address.to_string address

let load b ~width ~dst ~src =
  line b "  mov %s, %s" (Register.name width dst) (memory width src)

let store b ~width ~dst ~src =
  line b "  mov %s, %s" (memory width dst) (Register.name width src)

let store_immediate b ~width ~dst value =
  line b "  mov %s, %d" (memory width dst) value

let mov b ~width ~dst ~src =
  line b "  mov %s, %s" (Register.name width dst) (Register.name width src)

let immediate b ~width ~dst value =
  line b "  mov %s, %Ld" (Register.name width dst) value

let lea b ~dst ~src =
  line b "  lea %s, %s" (Register.name W64 dst) (Address.to_string src)

let zero_extend_byte b ~dst ~src =
  line b "  movzx %s, %s" (Register.name W32 dst) (Register.name W8 src)

type condition = Equal | Not_equal | Zero | Not_zero | Less | Greater

let condition_suffix = function
  | Equal -> "e"
  | Not_equal -> "ne"
  | Zero -> "z"
  | Not_zero -> "nz"
  | Less -> "l"
  | Greater -> "g"

let set b condition dst =
  line b "  set%s %s" (condition_suffix condition) (Register.name W8 dst)

let branch b condition target =
  line b "  j%s %s" (condition_suffix condition) target

let jump b target = line b "  jmp %s" target
let call b target = line b "  call %s" target
let call_register b target = line b "  call %s" (Register.name W64 target)
let push b reg = line b "  push %s" (Register.name W64 reg)

let cdq b ~width =
  match width with
  | W32 -> line b "  cdq"
  | W64 -> line b "  cqo"
  | W8 | W16 -> invalid_arg "x86: signed division requires W32 or W64"

let idiv b ~width reg =
  match width with
  | W32 | W64 -> line b "  idiv %s" (Register.name width reg)
  | W8 | W16 -> invalid_arg "x86: signed division requires W32 or W64"

let leave b = line b "  leave"
let ret b = line b "  ret"
let ud2 b = line b "  ud2"
let label b symbol = line b "%s:" symbol
let global b symbol = line b ".globl %s" symbol
let function_type b symbol = line b ".type %s, @function" symbol
let function_size b symbol = line b ".size %s, .-%s" symbol symbol
let align b value = line b ".balign %d" value
let section b name = line b ".section %s" name
let text b = line b ".text"
let intel_syntax b = line b ".intel_syntax noprefix"
let non_executable_stack b = line b ".section .note.GNU-stack,\"\",@progbits"
let blank b = line b ""
let long b value = line b "  .long %d" value
let quad b value = line b "  .quad %Ld" value
let quad_symbol b symbol = line b "  .quad %s" symbol
let zero b count = line b "  .zero %d" count

let bytes b bytes =
  let values =
    if String.length bytes = 0 then [ "0" ]
    else
      List.init (String.length bytes) (fun i ->
          string_of_int (Char.code bytes.[i]))
  in
  line b "  .byte %s" (String.concat ", " values)

let add b ~width ~dst ~src =
  line b "  add %s, %s" (Register.name width dst) (Register.name width src)

let add_immediate b ~width ~dst value =
  line b "  add %s, %Ld" (Register.name width dst) value

let sub b ~width ~dst ~src =
  line b "  sub %s, %s" (Register.name width dst) (Register.name width src)

let sub_immediate b ~width ~dst value =
  line b "  sub %s, %Ld" (Register.name width dst) value

let imul b ~width ~dst ~src =
  line b "  imul %s, %s" (Register.name width dst) (Register.name width src)

let xor b ~width ~dst ~src =
  line b "  xor %s, %s" (Register.name width dst) (Register.name width src)

let xor_immediate b ~width ~dst value =
  line b "  xor %s, %Ld" (Register.name width dst) value

let cmp b ~width ~dst ~src =
  line b "  cmp %s, %s" (Register.name width dst) (Register.name width src)

let cmp_immediate b ~width ~dst value =
  line b "  cmp %s, %Ld" (Register.name width dst) value

let test b ~width ~dst ~src =
  line b "  test %s, %s" (Register.name width dst) (Register.name width src)

let neg b ~width reg = line b "  neg %s" (Register.name width reg)
