type t =
  | Block_overlap
  | Emit_after_terminator
  | Terminate_closed_block
  | Unfinished_block
  | Void_call_in_expression
  | Void_variable
  | Break_outside_loop
  | Non_void_fall_through
  | Prim_arity

let to_string = function
  | Block_overlap -> "started a block while another was open"
  | Emit_after_terminator -> "emitted an instruction after a terminator"
  | Terminate_closed_block -> "terminated a closed block"
  | Unfinished_block -> "finished a function with a block still open"
  | Void_call_in_expression -> "a void call used as an expression"
  | Void_variable -> "a variable of type void"
  | Break_outside_loop -> "a break outside a loop"
  | Non_void_fall_through -> "control reached the end of a non-void method"
  | Prim_arity -> "a runtime primitive with the wrong number of operands"
