# Error-code vocabulary

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 41–45.

<!-- PDF page 41 -->

Chapter 5
Error-Code Vocabulary
This document defines the compile-error and runtime-abort categories used in conformance-test
contracts (see README.md for how test headers reference these). Student compilers emit the cor-
responding code in their stderr output; the conformance harness substring-matches against the
code rather than the human-readable message, so student compilers retain freedom over diagnostic
phrasing while the suite still validates that the right category of error is being caught.
Codes are stable across the semester: a code added in this vocabulary will not be renumbered
or removed without a course-wide announcement. The vocabulary may grow as edge cases surface
during the semester.
5.1 Compile-error categories
Organized by compiler phase. A given compile error must emit at least one of these codes; emitting
multiple codes is acceptable when an error genuinely spans phases (e.g., a missing constructor
flagged at both well-formedness and inheritance check time). The harness matches any of the
declared codes appearing in stderr.
5.1.1 Parse-phase errors
Code Trigger
E_RESERVED_KEYWORD_AS_IDENTIFIER
E_MALFORMED_CLASS_DECL
E_MALFORMED_CONSTRUCTOR
E_DELEGATION_BOTH_SUPER_AND_THIS
E_DELEGATION_NOT_FIRST_STATEMENT
An LO reserved keyword used where an identifier is required —
this, super, null, new, instanceof, extends, or a type keyword (int,
bool, String, void). Most commonly a type keyword in <ClassName>
position, e.g., extends String, extends int, or class String.
A <ClassDecl> lacks one of its required sections, has them in the
wrong order, or has empty [ ] brackets (constructor section must
have at least one declaration when present).
A constructor declaration whose name does not equal the enclosing
class’s name.
A constructor body contains both a super(...) and a this(...)
delegation. The grammar admits at most one delegation, only as
the optional first statement, so a body with both is rejected during
parsing.
A super(...) or this(...) delegation appears anywhere other than
the optional first statement of a constructor body. The grammar
admits the delegation prefix only in first position, so a misplaced
delegation is rejected during parsing.
31

<!-- PDF page 42 -->

32 CHAPTER 5. ERROR-CODE VOCABULARY
Code Trigger
E_INVALID_UNICODE_ESCAPE
E_PARSE_PHASE_OTHER
A \u{...} string escape denotes a value that is not a Unicode
scalar value — greater than U+10FFFF, or in the surrogate range
U+D800–U+DFFF.
Parse or lexer failure not covered by a more specific category in this
phase. The sentinel for the parse phase.
5.1.2 Well-formedness errors
Code Trigger
E_DUPLICATE_CLASS_NAME
E_DUPLICATE_FIELD
E_DUPLICATE_METHOD
E_DUPLICATE_CONSTRUCTOR_ARITY
E_FIELD_TYPED_VOID
E_FORMAL_TYPED_VOID
E_RETURN_IN_VOID_METHOD
E_RETURN_MISSING
E_RETURN_IN_CONSTRUCTOR
E_LOCAL_SHADOWS_FORMAL
E_WELL_FORMEDNESS_OTHER
Two class declarations with the same name in one program.
Two fields with the same name in one class’s field-parens.
Two methods with the same name in one class (LO has no method
overloading).
Two constructors in one class with the same parameter arity.
A field declared with type void. Only method return types may be
void.
A formal parameter declared with type void.
A return <Expr>; statement in a void-returning method. (LO has
no return; form; void methods have no return statements.)
A non-void method body where some control path reaches the end
without returning.
A return statement in a constructor body.
A local variable redeclares the name of a formal parameter within
the same scope.
Well-formedness violation not covered by a more specific category
in this phase. The sentinel for the well-formedness phase.
5.1.3 Name-resolution errors
Code Trigger
E_UNKNOWN_CLASS
E_UNKNOWN_METHOD
E_UNKNOWN_VARIABLE
E_RESERVED_CLASS_NAME
E_RESERVED_VARIABLE_NAME
E_THIS_OUTSIDE_INSTANCE
E_NAME_RESOLUTION_OTHER
A class name appears in a type position, new expression, extends
clause, cast, or instanceof without being declared anywhere in the
program.
A method name appears in a method-invocation position and is not
in the receiver’s effective method set.
A bare identifier appears in expression position and resolves to no
field, formal, local, or pre-bound name.
A class declaration uses a reserved class identifier (Input, Output, or
another reserved name; Main is permitted but must satisfy the
entry-point shape). String is a type keyword, not an identifier, so a
class named String is a parse error (E_RESERVED_KEYWORD_AS_
IDENTIFIER), not this code.
A user declaration (field, formal, local) uses a reserved variable
name (in, out, err).
The expression this appears outside a method or constructor body.
Name-resolution failure not covered by a more specific category in
this phase. The sentinel for the name-resolution phase.

<!-- PDF page 43 -->

5.1. COMPILE-ERROR CATEGORIES 33
5.1.4 Type-check errors
Code Trigger
E_TYPE_MISMATCH
E_ASSIGN_TYPE_MISMATCH
E_RETURN_TYPE_MISMATCH
E_ACTUAL_TYPE_MISMATCH
E_BINOP_TYPE_MISMATCH
E_UNOP_TYPE_MISMATCH
E_CONDITIONAL_TYPE_MISMATCH
E_ARITY_MISMATCH
E_RECEIVER_NOT_CLASS_TYPE
E_NULL_LITERAL_RECEIVER
E_NONVOID_CALL_AS_STATEMENT
E_VOID_CALL_IN_EXPRESSION
E_TYPE_CHECK_OTHER
An expression’s type is incompatible with its context, in a case not
covered by a more specific code below.
The right-hand side of an assignment is not assignment-compatible
with the left-hand side.
A returned expression’s type is not assignment-compatible with the
method’s declared return type.
An actual argument’s type is not assignment-compatible with the
corresponding formal parameter’s type. (Applies to method calls,
new, super(...), this(...).)
An operand of a binary operator has a type the operator doesn’t
accept.
An operand of a unary operator has a type the operator doesn’t
accept.
The two branches of a ternary ( e1 ? e2 : e3 ) have types with no
common supertype.
A method call, new, super(...), or this(...) provides a wrong
number of actual arguments.
The receiver in a method-call expression has a non-class static type.
The receiver in a method-call expression is the literal null
(statically detectable null dispatch).
A method-call statement (P19) invokes a non-void method; LO
requires a non-void result to be used, so it may not be discarded as
a bare statement.
A call to a void-returning method appears in expression / value
position; a void call may appear only as a call statement.
Type-check failure not covered by a more specific category in this
phase. The sentinel for the type-check phase.
5.1.5 Inheritance-check errors (LO-4)
Code Trigger
E_INHERITANCE_CYCLE
E_FIELD_SHADOWING
E_OVERRIDE_SIGNATURE_MISMATCH
E_MISSING_CONSTRUCTOR_IN_INHERITING_CLASS
E_SUPER_IN_ROOT_CLASS
E_SUPER_METHOD_IN_ROOT_CLASS
E_SUPER_METHOD_UNRESOLVED
E_DELEGATION_CYCLE
A class declaration’s extends chain transitively reaches the same
class.
A subclass declares a field whose name appears anywhere in an
ancestor’s effective fields.
A subclass declares a method whose name matches an ancestor’s
but whose parameter types or return type differ (LO requires
invariant overrides).
A class with an extends clause has no [ ] constructor section.
A super(...) call appears in a constructor of a class with no
extends clause.
A super.<MethodName>(...) expression appears in a method body of
a class with no extends clause.
A super.<MethodName>(...) call where <MethodName> does not appear
in any ancestor’s effective method set.
A this(...) delegation chain within one class forms a cycle
(includes a constructor that delegates to itself). Applies from LO-3,
where this(...) is introduced.

<!-- PDF page 44 -->

34 CHAPTER 5. ERROR-CODE VOCABULARY
Code Trigger
E_DELEGATION_ARITY_MISMATCH
E_INHERITANCE_CHECK_OTHER
A super(...) or this(...) call’s actual arity matches no
constructor’s formal arity in the target. Because the implicit
constructor is suppressed once any explicit constructor is declared,
a this(...) in a single-explicit-constructor class has no valid target
and fails here. The this(...) cases apply from LO-3.
Inheritance-check failure not covered by a more specific category in
this phase. The sentinel for the inheritance-check phase.
5.1.6 Cast and instanceof errors (LO-4)
Code Trigger
E_CAST_TARGET_NOT_CLASS
E_CAST_SOURCE_NOT_CLASS
E_CAST_UNRELATED_TYPES
E_INSTANCEOF_SOURCE_NOT_CLASS
E_CAST_INSTANCEOF_OTHER
A cast ( ( T ) e ) where T is not a class type (int, bool, String,
void).
A cast ( ( T ) e ) where e’s static type is not a class type.
A cast ( ( T ) e ) where neither T <: static-type-of-e nor
static-type-of-e <: T (sibling cast).
An instanceof expression ( e instanceof T ) where e’s static type
is not a class type.
Cast or instanceof check failure not covered by a more specific
category in this phase. The sentinel for the cast-and-instanceof
check phase.
5.1.7 Entry-point and program-shape errors
Code Trigger
E_NO_MAIN_CLASS
E_MAIN_CLASS_EXTENDS
E_NO_MAIN_METHOD
E_MAIN_METHOD_SIGNATURE
E_MAIN_NO_ZERO_ARG_CONSTRUCTOR
E_ENTRY_POINT_OTHER
The program does not declare a class named Main.
The Main class declaration includes an extends clause.
The Main class does not declare a method int main() with the
expected signature (no formals, int return).
The Main class declares a method named main but with wrong
signature (wrong return type, has formals).
The Main class lacks a zero-arg constructor reachable via new Main().
Entry-point or program-shape failure not covered by a more specific
category in this phase. The sentinel for the entry-point check phase.
5.2 Runtime-abort signals
Runtime aborts have native exit codes documented in the Runtime ABI chapter. The corresponding
header-comment line in a RuntimeAbortPrograms/ test references the exit code directly; the names
here are for cross-reference in this document.
Name
Native exit
code Trigger
ABORT_CAST_FAILURE 101 lo_cast_check called with an object whose runtime class is neither
target nor a descendant. Per the Runtime ABI chapter §3.5.

<!-- PDF page 45 -->

5.3. ADDING A NEW CODE 35
Name
Native exit
code Trigger
ABORT_NULL_RECEIVER 102 ABORT_READ_INT_
MALFORMED
ABORT_READ_BOOL_
MALFORMED
ABORT_STRING_REPEAT_
NEGATIVE
ABORT_OOM 110 Method invocation on a null receiver. The runtime detects on entry to
the dispatched method.
lo_read_int encounters input that is not a valid integer token.
ABORT_READ_INT_EOF 111 lo_read_int encounters end-of-input before any integer characters.
112 lo_read_bool encounters a token other than true or false.
120 lo_string_repeat called with negative count.
137 Heap exhausted; allocation failed even after a collection. 137 matches
Linux’s SIGKILL convention used by many OOM-killers, which makes
it discoverable for students familiar with that pattern.
These exit codes are mirrored in the Runtime ABI chapter at each emitting function (§3.1 for
OOM, §3.2 for string-repeat-negative, §3.5 for cast-failure and null-receiver, §3.7 for read failures).
Locked 2026-05-28.
5.3 Adding a new code
When the conformance suite needs to test for a new error category, the workflow is:
1. The new code’s row is drafted in this document with its trigger description.
2. The instructor reviews and approves the addition (low ceremony — usually a one-line confir-
mation).
3. The code lands in this document; tests using it can be added in the same commit.
4. Student compilers add support for emitting the new code in their next development cycle.
Removing or renaming a code requires more care: any test referencing the old code breaks, and
external materials (handouts, lecture slides) may name codes by their stable identifier. Removal
happens only at semester boundaries, with a course-wide announcement.
