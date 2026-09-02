# LiveOak-2 reference

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 14–18.

<!-- PDF page 14 -->

Chapter 2
LiveOak-2 Reference
LiveOak-2 is the procedural level: the object-free core of LO. It is the baseline the LiveOak-3 ref-
erence builds on (“What LO-3 adds over LO-2”). This document also recaps the two levels beneath
it — LO-0 (expressions, assignment, sequential flow) and LO-1 (structured control flow) — since
LO-2 subsumes them. The grammar is normative (the Grammar part of this reference, LiveOak-0
through LiveOak-2 tables); this document layers the semantics in prose and cites productions by
number.
2.1 The LO-0 → LO-1 → LO-2 core
• LiveOak-0 — expressions, assignment, sequential control flow. Integer, Boolean,
and string expressions in LO’s parens-heavy form; variable declarations; assignment (P17)
and the empty statement (P18); a <Block> (P12) of statements. An LO-0 program is a single
body (declarations followed by a block); see the LiveOak-0 grammar table.
• LiveOak-1 — structured control flow. Adds if (…) … else … (P14), while (…) … (P15),
and break; (P16).
• LiveOak-2 — procedural decomposition. Adds top-level functions with parameters and
a return value: a program (P2) becomes one or more function declarations (P7); functions take
formal parameters (P9), are invoked with actual arguments (P10) through the call expression
<MethodName>(<Actuals>?) (P24), and yield a value with return <Expr>; (P13). The entry
point is a top-level int main().
LO-2 has no classes or objects, no void, no call statement, and no I/O — those arrive
at LO-3 (see §6). The call-statement point deserves care: LO-2 does have a call expression (P24)
— fact(5) in expression position is how a function is invoked — what it lacks is the statement
form f(…); that discards its result. Because there is no void and no call statement, every function
returns a value and every call’s result is used.
2.2 Grammar
The LiveOak-0 through LiveOak-2 grammar is the Grammar part of this reference (the single
normative source); it is not restated here. Productions are cited by their stable number, and each
citation links to its grammar row. The notes below summarize LO-2’s semantics.
Two productions are LO-2-specific and worth flagging because LO-3 changes them: P2
(<Program> → (<MethodDecl>)*) replaces the LO-0/LO-1 single-body program, and P24 (<Expr> →
4

<!-- PDF page 15 -->

2.3. STATIC SEMANTICS 5
<MethodName>(<Actuals>?)) is the receiverless function call — LO-2 calls name the function di-
rectly because there are no objects. LO-3 removes P24 (every callable becomes an instance method,
invoked on a receiver) and reintroduces calls through a receiver.
2.3 Static semantics
2.3.1 Types
LO-2’s types are the three primitives int, bool, and String (P37–P39). There is no void (every
function returns a value) and no class type (classes arrive at LO-3). Operator/operand typing
is per the grammar’s General Comments: for integers + - * / % and the comparisons < > =; for
Booleans & (AND), | (OR) with short-circuit evaluation, and ! (NOT); for strings + (concatenation),
* (repetition by an integer),~ (reversal), and< > = (lexicographic comparison). No other operand
combination is legal.
Integer arithmetic is total — no undefined behavior. int is a 32-bit two’s-complement
integer. +,-
,
*, and integer~ (negation) wrap around modulo 2^32 on overflow. Division and
modulo are defined on every operand pair, following the RISC-V M-extension convention:
• x / 0 evaluates to -1 (all bits set) and x % 0 evaluates to x, for any x — division by zero does
not abort the program.
• (-2^31) / -1 evaluates to -2^31 (the mathematically correct 2^31 wraps) and (-2^31) % -1
evaluates to 0.
• In all other cases / truncates toward zero and % takes the sign of the dividend, as in Java and
C.
These definitions preserve the division identity x = ((x / y) * y) + (x % y) for every operand
pair, and they match what RISC-V hardware returns without trapping (RISC-V ISA manual, M
extension) — a deliberate choice over the trap-on-boundary behavior of x86-64 idiv, which the
code-generation chapters revisit.
String comparison is byte-wise, which is code-point order. String values are sequences
of UTF-8-encoded Unicode code points (the grammar’s P52 admits multi-byte characters in liter-
als). The comparisons<, >,
= order two strings by lexicographic comparison of their UTF-8 byte
sequences. Because UTF-8 is order-preserving — of two code points, the one with the larger scalar
value encodes to the byte-wise-greater sequence — byte order and code-point order coincide, so no
decoding is needed to compare correctly. (This is code-point order, not a locale-aware collation:
"Z" < "a" holds, since Z is U+005A and a is U+0061.)
Integer literals (P51). An integer literal is 0 or a nonzero digit followed by digits — leading
zeros are not admitted (007 is not a literal; it fails to parse). Literals are unsigned in the grammar;
negative values are written with the negation operator, (~5). A literal’s value must not exceed
2^31 - 1 (2147483647); a larger literal is a compile error. Because literals are unsigned and so
bounded, the most negative int, -2^31, is not writable as a single negated literal — it is obtained
by computation, e.g. ((~2147483647) + (~1)).
String literals (P52). The string char in P52 is any UTF-8-encoded Unicode code point
other than" or \ (backslash), or a C-style escape sequence: \", \\, \n, \t, \r, or \u{H…} with
one or more hex digits that must denote a Unicode scalar value (a value above U+10FFFF or in the
surrogate range U+D800–U+DFFF is E_INVALID_UNICODE_ESCAPE). A literal may not span source lines.
These rules are uniform across every LO level — strings are UTF-8 from LO-0 on.

<!-- PDF page 16 -->

6 CHAPTER 2. LIVEOAK-2 REFERENCE
2.3.2 Functions
A program is one or more function declarations (P2, P7). LO-2’s top-level callables use the
<MethodDecl> production (P7) — the same production that becomes a method once it moves in-
side a class at LO-3. Because they stand alone at LO-2, with no receiver and no enclosing class,
this reference calls them functions; from LO-3 onward the term is method. A function has a return
type (int/bool/String), a name, an optional formal-parameter list (P9), and a body { (<VarDecl>)*
(<Stmt>)+ } — local declarations followed by one or more statements. Function names are unique
within a program (LO has no overloading). Formal-parameter types are well-formed primitives.
Use before definition is allowed for function names. A call may reference a function
declared later in the program text — mutual recursion needs no forward declarations. Name
resolution for functions is over the whole program, not textual order; only variables must be declared
before use.
Entry point. Every LO-2 program must declare a top-level function int main() with no
formals; it is where execution begins (§4.3). A program without a conforming main is a compile
error.
2.3.3 Name resolution
Inside a function body, an identifier resolves in order to a local variable (declared in the leading
(<VarDecl>)*), then a formal parameter; a local may not duplicate a formal’s name in the
same scope. There are no fields (no classes), so those are the only variable bindings. There are
no global variables — LO has no program-scope variable declarations at any level, so every
variable is a local or a formal (from LO-3, also a field reached through a receiver). In a call
<MethodName>(…) (P24), the name resolves to a declared function; the number of actuals must
equal that function’s formal count, and each actual’s type must be assignment-compatible with the
corresponding formal’s type.
2.3.4 Well-formedness
Beyond the grammar, a well-formed LO-2 program satisfies:
• Function names are distinct; a conforming int main() is present.
• Return and formal types are well-formed primitives (no void formals).
• A function with return type T reaches a return <Expr>; along every control path, with <Expr>
assignment-compatible with T. (There is no void, so there is no return; form and no fall-
through.)
• break; (P16) appears only inside an enclosing while.
• In an assignment <Var> = <Expr>; (P17), the bare identifier resolves to a local or formal and
the right-hand side’s type is compatible with it.
2.4 Dynamic semantics
2.4.1 Expression evaluation
Evaluation follows the parenthesized structure. The conditional ( <Expr> ? <Expr> : <Expr> )
(P25) evaluates the condition first and then exactly one branch. Binary operations (P26) and
unary operations (P27) are interpreted by operand type (§3.1); Boolean & and | are short-circuit,
as in Java and C. A bare variable (P31) reads its current binding; a literal (P32) is its constant
value.

<!-- PDF page 17 -->

2.5. WORKED EXAMPLES 7
2.4.2 Function call
A call <MethodName>(<Actuals>?) (P24) evaluates its actuals left-to-right, binds them to fresh copies
of the callee’s formals, executes the callee’s body, and yields the value returned by return <Expr>;.
Parameter passing is call-by-value: the callee receives copies of the actuals’ values, and assigning
to a formal inside the callee is invisible to the caller. Recursion is permitted. Because LO-2 has no
void and no call statement, a call always occurs in expression position and its result is consumed.
2.4.3 Program execution
Execution runs main() and the process exits with the integer it returns as the process status. LO-2
has no I/O, so a program’s only observable output is its exit code — tests therefore signal success
through main’s return value.
2.5 Worked examples
2.5.1 A recursive factorial
int fact(int n) {
return ((n = 0) ? 1 : (n * fact((n + (~1)))));
}
int main() {
return fact(5);
}
fact multiplies n by the factorial of n - 1 — written (n + (~1)), since integer~ is negation, so
(~1) is -1 — with the base case fact(0) = 1 reached when (n = 0) holds; main returns 120 (that is,
5!), which becomes the process exit code. Note that fact does not validate its argument: there is no
check that n >= 0, so a negative argument recurses past the base case until the stack is exhausted.
LO has no exceptions, so argument validation is the caller’s concern — a recurring theme in the
worked examples.
2.5.2 String operations returning a verifiable code
int main() {
String s;
s = (("ab" * 3) + "!");
return ((s = "ababab!") ? 1 : 0);
}
* repeats the string and + concatenates; the program exits 1 iff the computed string equals the
expected literal (the LO-2 idiom for an exit-code-graded string test, since there is no I/O). Two
reminders: repetition takes the string on the left— ("ab" * 3) is legal, (3 * "ab") is a type error
— and the equality operator is=, not== (there is no== token in LO).
2.6 What LO-2 does not include
• No classes or objects — no class, new, this, fields, constructors, or instance methods; no
<ObjName> receiver. (LiveOak-3.)

<!-- PDF page 18 -->

8 CHAPTER 2. LIVEOAK-2 REFERENCE
• No void, no call statement, no I/O preamble — every function returns a value and
every call is an expression; there is no Input/Output or in/out/err. (LiveOak-3.)
• No inheritance, casts, or instanceof. (LiveOak-4.)
2.7 Relationship to the other documents
The grammar (LiveOak-0 through LiveOak-2 tables) is the normative source for productions and,
via its General Comments, for operator semantics; this document is the prose layer. LiveOak-3
extends LO-2 directly (the LiveOak-3 Reference chapter §1). The error-code vocabulary applies to
LO-2 for the front-end phases it reaches (parse, well-formedness, type-check, entry-point). The run-
time ABI’s object, vtable, and I/O surfaces are LO-3-and-up concerns; the ABI’s string operations,
however, back LO-2’s String values.
