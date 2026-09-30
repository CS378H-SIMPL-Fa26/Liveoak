The programs ported from the LO-2 conformance corpus exercise valid
primitive, Boolean, string, call, and conditional expressions.

  $ liveoakc check examples/lo2/test_33.lo
  $ liveoakc check examples/lo2/test_34.lo
  $ liveoakc check examples/lo2/test_35.lo

The type-check pass constructs a new tree and annotates every expression,
including nested calls and their arguments.

  $ liveoakc check -dump-after typecheck examples/lo2/test_35.lo
  === after typecheck ===
  (program
    (class Input
      (fields)
      (constructors)
      (methods
        (method int read_int (formals)
          (locals)
          (intrinsic read_int))
        (method bool read_bool (formals)
          (locals)
          (intrinsic read_bool))
        (method String read_string (formals)
          (locals)
          (intrinsic read_string))
        (method bool eof (formals)
          (locals)
          (intrinsic eof))))
    (class Output
      (fields)
      (constructors)
      (methods
        (method void print_int (formals (0 arg0 int))
          (locals)
          (intrinsic print_int))
        (method void print_bool (formals (0 arg0 bool))
          (locals)
          (intrinsic print_bool))
        (method void print_string (formals (0 arg0 String))
          (locals)
          (intrinsic print_string))
        (method void println (formals)
          (locals)
          (intrinsic println))))
    (class Main
      (fields)
      (constructors
        (constructor Main 0
          (formals)
          (locals)
          (body)))
      (methods
        (method int foo (formals)
          (locals)
          (block
            (return (typed int (int 10)))))
        (method int bar (formals (0 a int))
          (locals)
          (block
            (return
              (typed int
                (binary i+ (typed int (var 0 a)) (typed int (int 20)))))))
        (method int main (formals)
          (locals)
          (block
            (return
              (typed int
                (invoke
                  (typed Main (this))
                  (method-ref Main bar int (params int))
                  (typed int
                    (invoke
                      (typed Main (this))
                      (method-ref Main foo int (params))))))))))))

Variables carry their frame slot; declarations hoist into the method's
locals, so a nested block holds statements only.

  $ liveoakc check -dump-after typecheck examples/lo2/use_before_decl.lo
  === after typecheck ===
  (program
    (class Input
      (fields)
      (constructors)
      (methods
        (method int read_int (formals)
          (locals)
          (intrinsic read_int))
        (method bool read_bool (formals)
          (locals)
          (intrinsic read_bool))
        (method String read_string (formals)
          (locals)
          (intrinsic read_string))
        (method bool eof (formals)
          (locals)
          (intrinsic eof))))
    (class Output
      (fields)
      (constructors)
      (methods
        (method void print_int (formals (0 arg0 int))
          (locals)
          (intrinsic print_int))
        (method void print_bool (formals (0 arg0 bool))
          (locals)
          (intrinsic print_bool))
        (method void print_string (formals (0 arg0 String))
          (locals)
          (intrinsic print_string))
        (method void println (formals)
          (locals)
          (intrinsic println))))
    (class Main
      (fields)
      (constructors
        (constructor Main 0
          (formals)
          (locals)
          (body)))
      (methods
        (method int main (formals)
          (locals (0 b bool) (1 t int))
          (block
            (assign 0 b (typed bool (bool true)))
            (assign 1 t (typed int (int 2)))
            (if
              (typed bool (var 0 b))
              (block
                (assign 1 t (typed int (int 1))))
              (block
                (skip)))
            (return (typed int (var 1 t))))))))

Overloaded operators resolve to monomorphic ones.

  $ liveoakc check -dump-after typecheck examples/lo2/string_ops.lo
  === after typecheck ===
  (program
    (class Input
      (fields)
      (constructors)
      (methods
        (method int read_int (formals)
          (locals)
          (intrinsic read_int))
        (method bool read_bool (formals)
          (locals)
          (intrinsic read_bool))
        (method String read_string (formals)
          (locals)
          (intrinsic read_string))
        (method bool eof (formals)
          (locals)
          (intrinsic eof))))
    (class Output
      (fields)
      (constructors)
      (methods
        (method void print_int (formals (0 arg0 int))
          (locals)
          (intrinsic print_int))
        (method void print_bool (formals (0 arg0 bool))
          (locals)
          (intrinsic print_bool))
        (method void print_string (formals (0 arg0 String))
          (locals)
          (intrinsic print_string))
        (method void println (formals)
          (locals)
          (intrinsic println))))
    (class Main
      (fields)
      (constructors
        (constructor Main 0
          (formals)
          (locals)
          (body)))
      (methods
        (method int main (formals)
          (locals (0 s String) (1 t String) (2 b bool))
          (block
            (assign 0 s
              (typed String
                (binary s* (typed String (string "ab")) (typed int (int 3)))))
            (assign 1 t (typed String (unary s~ (typed String (var 0 s)))))
            (assign 2 b
              (typed bool
                (cond
                  (typed bool
                    (binary s<
                      (typed String (var 0 s))
                      (typed String (var 1 t))))
                  (typed bool
                    (binary s=
                      (typed String (var 0 s))
                      (typed String (string "ababab"))))
                  (typed bool (bool false)))))
            (return
              (typed int
                (cond
                  (typed bool (var 2 b))
                  (typed int (int 1))
                  (typed int (int 0))))))))))

Assignments require the value to have the variable's declared type.

  $ printf 'class Main () {\nint main() { int x; x = true; return 0; }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_ASSIGN_TYPE_MISMATCH]: assignment value has type bool; expected int
  [1]

An if, while, or ternary condition must be Boolean. These contextual failures
use the general type-mismatch code because no more specific code applies.

  $ printf 'class Main () {\nint main() { if (1) { return 0; } else { return 1; } }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_TYPE_MISMATCH]: if condition has type int; expected bool
  [1]

  $ printf 'class Main () {\nint main() { while ("yes") { break; } return 0; }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_TYPE_MISMATCH]: while condition has type String; expected bool
  [1]

  $ printf 'class Main () {\nint main() { return (1 ? 2 : 3); }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_TYPE_MISMATCH]: conditional condition has type int; expected bool
  [1]

Return expressions must agree with their methods' declared return types.

  $ liveoakc check examples/lo2-errors/test_11.lo
  examples/lo2-errors/test_11.lo:5: error[E_RETURN_TYPE_MISMATCH]: return expression has type bool; expected int
  [1]

Binary operators reject unsupported operand combinations. Calls to methods
declared later still have their resolved return types.

  $ liveoakc check examples/lo2-errors/test_3.lo
  examples/lo2-errors/test_3.lo:5: error[E_BINOP_TYPE_MISMATCH]: operator '+' cannot be applied to bool and String
  [1]

  $ liveoakc check examples/lo2-errors/test_5.lo
  examples/lo2-errors/test_5.lo:5: error[E_BINOP_TYPE_MISMATCH]: operator '*' cannot be applied to bool and String
  [1]

  $ liveoakc check examples/lo2-errors/test_7.lo
  examples/lo2-errors/test_7.lo:8: error[E_BINOP_TYPE_MISMATCH]: operator '|' cannot be applied to int and int
  [1]

  $ liveoakc check examples/lo2-errors/test_8.lo
  examples/lo2-errors/test_8.lo:5: error[E_BINOP_TYPE_MISMATCH]: operator '>' cannot be applied to bool and String
  [1]

  $ liveoakc check examples/lo2-errors/test_24.lo
  examples/lo2-errors/test_24.lo:5: error[E_BINOP_TYPE_MISMATCH]: operator '=' cannot be applied to String and bool
  [1]

The grammar gives = to int, String and class types only; Booleans have no
equality operator.

  $ liveoakc check examples/lo2-errors/bool_equality.lo
  examples/lo2-errors/bool_equality.lo:6: error[E_BINOP_TYPE_MISMATCH]: operator '=' cannot be applied to bool and bool
  [1]

Unary operators enforce their operand types.

  $ printf 'class Main () {\nbool main() { return (!1); }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_UNOP_TYPE_MISMATCH]: operand of '!' has type int; expected bool
  [1]

  $ printf 'class Main () {\nint main() { return (~true); }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_UNOP_TYPE_MISMATCH]: operator '~' cannot be applied to bool
  [1]

Calls require the declared number of actual arguments.

  $ liveoakc check examples/lo2-errors/test_2.lo
  examples/lo2-errors/test_2.lo:6: error[E_ARITY_MISMATCH]: method 'Main.xyz' expects 4 arguments but received 3
  [1]

  $ liveoakc check examples/lo2-errors/test_4.lo
  examples/lo2-errors/test_4.lo:6: error[E_ARITY_MISMATCH]: method 'Main.xyz' expects 2 arguments but received 3
  [1]

  $ liveoakc check examples/lo2-errors/test_6.lo
  examples/lo2-errors/test_6.lo:9: error[E_ARITY_MISMATCH]: method 'Main.foo' expects 1 arguments but received 2
  [1]

Actual arguments must agree with their corresponding formal parameter types.

  $ liveoakc check examples/lo2-errors/test_22.lo
  examples/lo2-errors/test_22.lo:6: error[E_ACTUAL_TYPE_MISMATCH]: argument 2 of method 'Main.xyz' has type int; expected String
  [1]

Both branches of a conditional expression must have the same type.

  $ printf 'class Main () {\nint main() { return (true ? 1 : false); }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_CONDITIONAL_TYPE_MISMATCH]: conditional branches have incompatible types: int and bool
  [1]

LO-3: null has its own type, below every class type: it fits any class-typed
slot, compares with any reference (itself included), and joins with a class
in a conditional.

  $ printf 'class A () { int get() { return 1; } }\nclass Main () {\nint main() { A a; a = null; a = (true ? null : new A()); a = (false ? null : null); return this.f(null); }\nint f(A x) { return ((x = null) ? 0 : ((null = x) ? 0 : 1)); }\nA g() { return null; }\n}\n' | liveoakc check -

  $ printf 'class Main () {\nint main() { return ((null = null) ? 1 : 0); }\n}\n' | liveoakc check -

The null type is compatible with class types only; elsewhere it is rejected
under the code of its context.

  $ printf 'class Main () {\nint main() { int x; x = null; return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_ASSIGN_TYPE_MISMATCH]: assignment value has type null; expected int
  [1]
  $ printf 'class Main () {\nint main() { return null; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_RETURN_TYPE_MISMATCH]: return expression has type null; expected int
  [1]
  $ printf 'class Main () {\nint main() { String s; return ((s = null) ? 1 : 0); }\n}\n' | liveoakc check -
  <stdin>:2: error[E_BINOP_TYPE_MISMATCH]: operator '=' cannot be applied to String and null
  [1]
  $ printf 'class Main () {\nint main() { return (true ? 1 : null); }\n}\n' | liveoakc check -
  <stdin>:2: error[E_CONDITIONAL_TYPE_MISMATCH]: conditional branches have incompatible types: int and null
  [1]
  $ printf 'class Main () {\nint main() { while (null) { break; } return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_TYPE_MISMATCH]: while condition has type null; expected bool
  [1]

Class types are distinct: equality, conditionals, and returns need the
same class on both sides.

  $ printf 'class A () { int a() { return 1; } }\nclass B () { int b() { return 2; } }\nclass Main () {\nint main() { A a; B b; return ((a = b) ? 1 : 0); }\n}\n' | liveoakc check -
  <stdin>:4: error[E_BINOP_TYPE_MISMATCH]: operator '=' cannot be applied to A and B
  [1]
  $ printf 'class A () { int a() { return 1; } }\nclass B () { int b() { return 2; } }\nclass Main () {\nint main() { A a; B b; a = (true ? a : b); return 0; }\n}\n' | liveoakc check -
  <stdin>:4: error[E_CONDITIONAL_TYPE_MISMATCH]: conditional branches have incompatible types: A and B
  [1]
  $ printf 'class A () { int a() { return 1; } }\nclass B () { int b() { return 2; } }\nclass Main () {\nA f() { return new B(); }\nint main() { return 0; }\n}\n' | liveoakc check -
  <stdin>:4: error[E_RETURN_TYPE_MISMATCH]: return expression has type B; expected A
  [1]

Class-typed operands are rejected by the arithmetic, Boolean, and unary
operators and by conditions.

  $ printf 'class Main () {\nint main() { Main m; return (m + m); }\n}\n' | liveoakc check -
  <stdin>:2: error[E_BINOP_TYPE_MISMATCH]: operator '+' cannot be applied to Main and Main
  [1]
  $ printf 'class Main () {\nint main() { Main m; return ((m & m) ? 1 : 0); }\n}\n' | liveoakc check -
  <stdin>:2: error[E_BINOP_TYPE_MISMATCH]: operator '&' cannot be applied to Main and Main
  [1]
  $ printf 'class Main () {\nint main() { Main m; m = (~m); return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_UNOP_TYPE_MISMATCH]: operator '~' cannot be applied to Main
  [1]
  $ printf 'class Main () {\nint main() { Main m; if (m) { return 0; } else { return 1; } }\n}\n' | liveoakc check -
  <stdin>:2: error[E_TYPE_MISMATCH]: if condition has type Main; expected bool
  [1]

Receivers must have a class type. The null literal is caught even in
parentheses; a null-only conditional has no class to dispatch on.

  $ printf 'class Main () {\nint main() { int x; x.main(); return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_RECEIVER_NOT_CLASS_TYPE]: method receiver must have a class type, found int
  [1]
  $ printf 'class Main () {\nint main() { return ("s").main(); }\n}\n' | liveoakc check -
  <stdin>:2: error[E_RECEIVER_NOT_CLASS_TYPE]: method receiver must have a class type, found String
  [1]
  $ printf 'class Main () {\nint main() { (null).main(); return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_NULL_LITERAL_RECEIVER]: a null literal cannot be a method receiver
  [1]
  $ printf 'class Main () {\nint main() { return ((true ? null : null)).main(); }\n}\n' | liveoakc check -
  <stdin>:2: error[E_RECEIVER_NOT_CLASS_TYPE]: method receiver must have a class type, found null
  [1]
  $ printf 'class Main () {\nint main() { this.nope(); return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_UNKNOWN_METHOD]: class 'Main' has no method 'nope'
  [1]

Receivers may be this, a variable, an allocation, or a chained call.

  $ printf 'class A () { A self() { return this; } int get() { return 7; } }\nclass Main () {\nint main() { A a; a = new A(); return (((new A()).self()).get() + (a.self()).get()); }\n}\n' | liveoakc check -

Void calls are statements; non-void calls are values.

  $ printf 'class Main () {\nvoid v() { ; }\nint main() { int x; x = this.v(); return 0; }\n}\n' | liveoakc check -
  <stdin>:3: error[E_VOID_CALL_IN_EXPRESSION]: void method 'Main.v' cannot be used as a value
  [1]
  $ printf 'class Main () {\nvoid v() { ; }\nint main() { return (this.v() ? 1 : 0); }\n}\n' | liveoakc check -
  <stdin>:3: error[E_VOID_CALL_IN_EXPRESSION]: void method 'Main.v' cannot be used as a value
  [1]
  $ printf 'class Main () {\nvoid v() { ; }\nint f(int x) { return x; }\nint main() { return this.f(this.v()); }\n}\n' | liveoakc check -
  <stdin>:4: error[E_VOID_CALL_IN_EXPRESSION]: void method 'Main.v' cannot be used as a value
  [1]
  $ printf 'class Main () {\nvoid v() { ; }\nint main() { return (1 + this.v()); }\n}\n' | liveoakc check -
  <stdin>:3: error[E_VOID_CALL_IN_EXPRESSION]: void method 'Main.v' cannot be used as a value
  [1]
  $ printf 'class Main () {\nint main() { this.main(); return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_NONVOID_CALL_AS_STATEMENT]: non-void method 'Main.main' cannot be used as a statement
  [1]
  $ printf 'class Main () {\nint main() { in.read_int(); return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_NONVOID_CALL_AS_STATEMENT]: non-void method 'Input.read_int' cannot be used as a statement
  [1]

Preamble methods are typed like user methods, the pre-bound names may be
passed as actuals, and each preamble class has only its own role's methods.

  $ printf 'class Main () {\nvoid log(Output sink, String m) { sink.print_string(m); sink.println(); }\nint main() { int n; n = in.read_int(); this.log(out, "n"); this.log(err, "e"); out.print_int(n); return (in.eof() ? 0 : 1); }\n}\n' | liveoakc check -
  $ printf 'class Main () {\nint main() { out.print_int("x"); return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_ACTUAL_TYPE_MISMATCH]: argument 1 of method 'Output.print_int' has type String; expected int
  [1]
  $ printf 'class Main () {\nint main() { in.print_int(1); return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_UNKNOWN_METHOD]: class 'Input' has no method 'print_int'
  [1]
  $ printf 'class Main () {\nint main() { out.read_int(); return 0; }\n}\n' | liveoakc check -
  <stdin>:2: error[E_UNKNOWN_METHOD]: class 'Output' has no method 'read_int'
  [1]

Allocation checks actuals against the selected constructor, implicit or
explicit; delegation checks them against the target constructor.

  $ printf 'class A (int x; String s;) { int get() { return x; } }\nclass Main () {\nint main() { A a; a = new A("s", 1); return 0; }\n}\n' | liveoakc check -
  <stdin>:3: error[E_ACTUAL_TYPE_MISMATCH]: argument 1 of constructor 'A' has type String; expected int
  [1]
  $ printf 'class A (int x;) [ A(int v) { x = v; } A() { this("s"); } ] { int get() { return x; } }\nclass Main () {\nint main() { return 0; }\n}\n' | liveoakc check -
  <stdin>:1: error[E_ACTUAL_TYPE_MISMATCH]: argument 1 of delegation in 'A' has type String; expected int
  [1]
  $ printf 'class A () { void set(int v) { ; } }\nclass Main () {\nint main() { A a; a = new A(); a.set(a); return 0; }\n}\n' | liveoakc check -
  <stdin>:3: error[E_ACTUAL_TYPE_MISMATCH]: argument 1 of method 'A.set' has type A; expected int
  [1]

Frame variables resolve before fields. The dump distinguishes a slot from
a field index and shows the synthesized constructor.

  $ printf 'class C (int x;) {\nint get(int x) { return x; }\nint fld() { return x; }\n}\nclass Main () {\nint main() { return (new C(1)).fld(); }\n}\n' | liveoakc check -dump-after typecheck -
  === after typecheck ===
  (program
    (class Input
      (fields)
      (constructors)
      (methods
        (method int read_int (formals)
          (locals)
          (intrinsic read_int))
        (method bool read_bool (formals)
          (locals)
          (intrinsic read_bool))
        (method String read_string (formals)
          (locals)
          (intrinsic read_string))
        (method bool eof (formals)
          (locals)
          (intrinsic eof))))
    (class Output
      (fields)
      (constructors)
      (methods
        (method void print_int (formals (0 arg0 int))
          (locals)
          (intrinsic print_int))
        (method void print_bool (formals (0 arg0 bool))
          (locals)
          (intrinsic print_bool))
        (method void print_string (formals (0 arg0 String))
          (locals)
          (intrinsic print_string))
        (method void println (formals)
          (locals)
          (intrinsic println))))
    (class C
      (fields
        (field C 0 x int))
      (constructors
        (constructor C 1
          (formals (0 x int))
          (locals)
          (body
            (assign field C 0 x (typed int (var 0 x))))))
      (methods
        (method int get (formals (0 x int))
          (locals)
          (block
            (return (typed int (var 0 x)))))
        (method int fld (formals)
          (locals)
          (block
            (return (typed int (var field C 0 x)))))))
    (class Main
      (fields)
      (constructors
        (constructor Main 0
          (formals)
          (locals)
          (body)))
      (methods
        (method int main (formals)
          (locals)
          (block
            (return
              (typed int
                (invoke
                  (typed C
                    (new
                      (constructor-ref C 1 (params int))
                      (typed int (int 1))))
                  (method-ref C fld int (params))))))))))

Explicit constructors carry their delegation and typed field stores.

  $ liveoakc check -dump-after typecheck examples/lo3/classes.lo
  === after typecheck ===
  (program
    (class Input
      (fields)
      (constructors)
      (methods
        (method int read_int (formals)
          (locals)
          (intrinsic read_int))
        (method bool read_bool (formals)
          (locals)
          (intrinsic read_bool))
        (method String read_string (formals)
          (locals)
          (intrinsic read_string))
        (method bool eof (formals)
          (locals)
          (intrinsic eof))))
    (class Output
      (fields)
      (constructors)
      (methods
        (method void print_int (formals (0 arg0 int))
          (locals)
          (intrinsic print_int))
        (method void print_bool (formals (0 arg0 bool))
          (locals)
          (intrinsic print_bool))
        (method void print_string (formals (0 arg0 String))
          (locals)
          (intrinsic print_string))
        (method void println (formals)
          (locals)
          (intrinsic println))))
    (class Greeter
      (fields
        (field Greeter 0 prefix String))
      (constructors
        (constructor Greeter 0
          (formals)
          (locals)
          (delegate
            (constructor-ref Greeter 1 (params String))
            (typed String (string "Hello, ")))
          (body))
        (constructor Greeter 1
          (formals (0 value String))
          (locals)
          (body
            (assign field Greeter 0 prefix (typed String (var 0 value))))))
      (methods
        (method String hello (formals (0 name String))
          (locals)
          (block
            (return
              (typed String
                (binary s+
                  (typed String (var field Greeter 0 prefix))
                  (typed String (var 0 name)))))))
        (method void print (formals (0 name String))
          (locals)
          (block
            (invoke-stmt
              (typed Output (var global out))
              (method-ref Output print_string void (params String))
              (typed String
                (invoke
                  (typed Greeter (this))
                  (method-ref Greeter hello String (params String))
                  (typed String (var 0 name)))))))))
    (class Main
      (fields
        (field Main 0 greeter Greeter))
      (constructors
        (constructor Main 0
          (formals)
          (locals)
          (body
            (assign field Main 0 greeter (typed null (null))))))
      (methods
        (method int main (formals)
          (locals (0 local Greeter))
          (block
            (assign 0 local
              (typed Greeter (new (constructor-ref Greeter 0 (params)))))
            (assign field Main 0 greeter (typed null (null)))
            (invoke-stmt
              (typed Greeter (var 0 local))
              (method-ref Greeter print void (params String))
              (typed String (string "LiveOak")))
            (invoke-stmt
              (typed Greeter
                (new
                  (constructor-ref Greeter 1 (params String))
                  (typed String (string "Hi, "))))
              (method-ref Greeter print void (params String))
              (typed String (string "LO-3")))
            (return (typed int (int 0))))))))
