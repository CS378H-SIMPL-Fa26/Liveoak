open Register

let line b fmt = Printf.ksprintf (fun s -> Buffer.add_string b (s ^ "\n")) fmt

module Address = struct
  type t = Base of Register.t * int option | Rip of string

  let base r = Base (r, None)
  let base_disp r d = Base (r, Some d)
  let rip symbol = Rip symbol

  let frame_offset = function
    | Base (Rbp, offset) -> Option.value offset ~default:0
    | _ -> invalid_arg "not a frame-relative address"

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

type condition =
  | Equal
  | Not_equal
  | Zero
  | Not_zero
  | Less
  | Less_equal
  | Greater
  | Greater_equal

let condition_suffix = function
  | Equal -> "e"
  | Not_equal -> "ne"
  | Zero -> "z"
  | Not_zero -> "nz"
  | Less -> "l"
  | Less_equal -> "le"
  | Greater -> "g"
  | Greater_equal -> "ge"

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

let quoted text =
  let b = Buffer.create (String.length text + 2) in
  Buffer.add_char b '"';
  String.iter
    (function
      | ('"' | '\\') as c ->
          Buffer.add_char b '\\';
          Buffer.add_char b c
      | c -> Buffer.add_char b c)
    text;
  Buffer.add_char b '"';
  Buffer.contents b

let source_file b ~directory name =
  line b ".file 0 %s %s" (quoted directory) (quoted name)

let source_line b number = line b ".loc 0 %d 0 is_stmt 1" number
let function_line b number = line b ".loc 0 %d 0 is_stmt 0" number
let prologue_end b number = line b ".loc 0 %d 0 is_stmt 1 prologue_end" number
let cfi_start b = line b ".cfi_startproc"
let cfi_end b = line b ".cfi_endproc"

let cfi_cfa b register offset =
  line b ".cfi_def_cfa %s, %d" (Register.name W64 register) offset

let cfi_offset b register offset =
  line b ".cfi_offset %s, %d" (Register.name W64 register) offset

let cfi_restore b register =
  line b ".cfi_restore %s" (Register.name W64 register)

let cfi_remember_state b = line b ".cfi_remember_state"
let cfi_restore_state b = line b ".cfi_restore_state"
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

let add_immediate b ~width ~dst value =
  line b "  add %s, %Ld" (Register.name width dst) value

let sub_immediate b ~width ~dst value =
  line b "  sub %s, %Ld" (Register.name width dst) value

let xor b ~width ~dst ~src =
  line b "  xor %s, %s" (Register.name width dst) (Register.name width src)

let cmp_immediate b ~width ~dst value =
  line b "  cmp %s, %Ld" (Register.name width dst) value

let test b ~width ~dst ~src =
  line b "  test %s, %s" (Register.name width dst) (Register.name width src)

module Operand = struct
  type t = Register of Register.t | Immediate of int64 | Memory of Address.t
end

let operand width = function
  | Operand.Register r -> Register.name width r
  | Immediate n -> Int64.to_string n
  | Memory address -> memory width address

let two name ~width ~dst ~src =
  match (dst, src) with
  | Operand.Immediate _, _ -> invalid_arg ("x86: " ^ name ^ " into an immediate")
  | Memory _, Operand.Memory _ ->
      invalid_arg ("x86: " ^ name ^ " with two memory operands")
  | _ ->
      Printf.sprintf "  %s %s, %s" name (operand width dst) (operand width src)

type arithmetic = Add | Sub | Imul | Xor | Cmp | Mov

let arithmetic_name = function
  | Add -> "add"
  | Sub -> "sub"
  | Imul -> "imul"
  | Xor -> "xor"
  | Cmp -> "cmp"
  | Mov -> "mov"

let arithmetic b op ~width ~dst ~src =
  (match (op, dst) with
  | Imul, Operand.Register _ | (Add | Sub | Xor | Cmp | Mov), _ -> ()
  | Imul, _ -> invalid_arg "x86: imul writes a register");
  line b "%s" (two (arithmetic_name op) ~width ~dst ~src)

let imul_immediate b ~width ~dst ~src value =
  (match src with
  | Operand.Immediate _ -> invalid_arg "x86: imul of an immediate"
  | _ -> ());
  line b "  imul %s, %s, %Ld" (Register.name width dst) (operand width src)
    value

let negate b ~width dst = line b "  neg %s" (operand width dst)
let push_operand b src = line b "  push %s" (operand W64 src)
