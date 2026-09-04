Type checking accepts the primitive and string operator overloads used by LO-2.

  $ printf 'String reverse(String s) { return (~s); }\nint main() { String s; s = (reverse("ab") + ("c" * 2)); return ((s = "bacc") ? 0 : 1); }\n' | liveoakc check -

Boolean operators, nested calls, and conditionals type-check.

  $ printf 'bool both(bool a, bool b) { return (a & b); }\nbool invert(bool b) { return (!b); }\nint main() { return (both(true, invert(false)) ? 0 : 1); }\n' | liveoakc check -

Assignments require the value to have the variable's declared type.

  $ printf 'int main() { int x; x = true; return 0; }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: assignment to 'x' has type bool; expected int
  [1]

Conditions must be boolean.

  $ printf 'int main() { if (1) { return 0; } else { return 1; } }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: if condition has type int; expected bool
  [1]

  $ printf 'int main() { while ("yes") { break; } return 0; }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: while condition has type String; expected bool
  [1]

A return expression must agree with its method's declared result type.

  $ printf 'bool answer() { return 42; }\nint main() { return 0; }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: return expression has type int; expected bool
  [1]

Operators reject unsupported operand combinations.

  $ printf 'int main() { return (1 + "x"); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: operator '+' cannot be applied to int and String
  [1]

Arithmetic operators require integers.

  $ printf 'int main() { return (true - false); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: operator '-' cannot be applied to bool and bool
  [1]

  $ printf 'int main() { return ("x" * "y"); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: operator '*' cannot be applied to String and String
  [1]

Boolean operators require booleans.

  $ printf 'bool main() { return (1 | 2); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: operator '|' cannot be applied to int and int
  [1]

Equality and ordering require compatible operand types.

  $ printf 'bool main() { return (1 = true); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: operator '=' cannot be applied to int and bool
  [1]

  $ printf 'bool main() { return ("one" < 2); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: operator '<' cannot be applied to String and int
  [1]

Unary operators enforce their operand types.

  $ printf 'bool main() { return (!1); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: operand of '!' has type int; expected bool
  [1]

  $ printf 'int main() { return (~true); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: operator '~' cannot be applied to bool
  [1]

Calls require the right arity and argument types.

  $ printf 'int f(int x, bool b) { return x; }\nint main() { return f(1); }\n' | liveoakc check -
  <stdin>:2: error[E_WRONG_ARGUMENT_COUNT]: method 'f' expects 2 arguments but received 1
  [1]

  $ printf 'int f() { return 0; }\nint main() { return f(1); }\n' | liveoakc check -
  <stdin>:2: error[E_WRONG_ARGUMENT_COUNT]: method 'f' expects 0 arguments but received 1
  [1]

  $ printf 'int f(int x) { return x; }\nint main() { return f(false); }\n' | liveoakc check -
  <stdin>:2: error[E_TYPE_MISMATCH]: argument 1 of method 'f' has type bool; expected int
  [1]

Both branches of a conditional expression must agree.

  $ printf 'int main() { return (1 ? 2 : 3); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: conditional condition has type int; expected bool
  [1]

  $ printf 'int main() { return (true ? 1 : false); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: conditional branches have different types: int and bool
  [1]
