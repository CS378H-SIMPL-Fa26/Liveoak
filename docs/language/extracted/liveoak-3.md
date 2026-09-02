# LiveOak-3 reference

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 19–29.

<!-- PDF page 19 -->

Chapter 3
LiveOak-3 Reference
LiveOak-3 is the object-and-class level of LiveOak. It adds class declarations, instance methods,
object allocation, and the implicit-receiver expressions this and null to the procedural language
defined by LO-2. The class declaration separates field declarations from explicit constructors — a
shape that the inheritance and casts of LO-4 build on directly — using a section-based structure
that keeps parsing simple: parentheses delimit fields, brackets delimit constructors, braces delimit
methods.
This document is the design reference for LO-3 as a standalone language level. The full grammar
tables (the Grammar part of this reference, covering LO-0 through LO-4) are the canonical syn-
tactic source; this document describes static and dynamic semantics, name resolution, and worked
examples.
3.1 What LO-3 adds over LO-2
LO-2 has top-level method declarations, structured control flow, and primitive types. LO-3 wraps
those methods inside class declarations and adds the machinery for object-oriented programming
without inheritance:
• A program is now a sequence of class declarations rather than method declarations. Methods
live inside classes.
• Each class declares some number of fields (state) and some number of methods (behavior).
• Each class may declare zero or more explicit constructors. A class with no explicit constructors
uses an implicit constructor derived from its field list.
• Object creation via new <ClassName>(...) allocates a new object and invokes a constructor.
• The expression this refers to the current receiver inside method or constructor bodies.
• The expression null is a value compatible with any class-typed location.
• Method invocation is on an object via the syntax <receiver> . <MethodName>(...), where the
receiver is a variable or this.
LO-3 has no inheritance, no extends, no super, and no casts. Those arrive in LO-4.
3.2 Grammar
The LiveOak grammar — the full production set, with the per-level added / modified / deleted
markers — is the single normative source and is not restated here. In the combined reference it
9

<!-- PDF page 20 -->

10 CHAPTER 3. LIVEOAK-3 REFERENCE
is the Grammar part (the LiveOak-3 production table). Productions are cited throughout this
document by their stable number (P1–P53), and each citation links to its row in the grammar. The
notes below summarize what LO-3 changes relative to LO-2.
Productions P4 (<ClassDecl>), P5 (<ConstructorDecl>), and P7 (<MethodDecl>) carry the new
class machinery:
• Method and constructor bodies are single-braced. A method body is the direct form
{ (<VarDecl>)* (<Stmt>)+ } (P7) — declarations then statements inside one pair of braces,
not a nested block. P5 follows the same single-braced shape for constructor bodies. There
is no separate body nonterminal (the P8 slot is empty); <Block> at P12 stays defined and is
used by if (P14) and while (P15).
• Calls move to a receiver. P23 (<Expr> → <ObjName> . <MethodName>(...)) invokes a
method on a receiver, where the new nonterminal <ObjName> (P46–P49) names the receiver
role precisely. The LO-2 receiverless call form <Expr> → <MethodName>(...) is correspondingly
removed (its P24 slot is empty — every LO-3 callable is an instance method).
• A method-call statement appears. P19 (<Stmt> → <ObjName> . <MethodName>(...) ;) is
new in LO-3 — the statement form of the P23 call expression, needed now that LO-3 has
void-returning methods and the Input/Output preamble.
• New productions. P46–P49 (<ObjName>) and P35 (<Type> → void) are new at LO-3 — LO-2
has no void, since every LO-2 function returns a value; void arrives together with the method-
call statement that can discard no result. P2 and P3 hold the <Program> forms of the lower
levels and are empty in LO-3.
• Reserved for LO-4. P6 (super(...) constructor), P29 (cast), P30 (instanceof), and P48
(<ObjName> → super).
String literals (P52) are unchanged from the lower levels — UTF-8 characters and the C-style
escape set, defined in the LiveOak-2 chapter §3.1 — and <String> values remain sequences of
Unicode code points stored as UTF-8, consistent with the runtime ABI.
Parsing note (LL(2)). The parser is LL(2); a first-time reader can skip this paragraph.
The three-section class body — parens for fields, brackets for constructors, braces for methods
— eliminates the disambiguation problem that would otherwise arise between field declarations,
constructors, and method declarations: each section is internally homogeneous and the section
boundaries are unambiguous on a single token of lookahead. The remaining disambiguations are:
• Constructors within the brackets are recognized by the leading <ClassName> ( form,
distinct from a closing ].
• The <ObjName> alternatives in P23 are distinguished by first token: an identifier opens
<Var> (P46), the keyword this opens the this form (P47), and ( opens the parenthesized
form (P49).
• The parenthesized alternative shares its leading ( with P25, P26, P27, and P28; the
parser fully parses the parenthesized expression and then looks at the token after the closing
) — a. continues into a method call (treating the parenthesized expression as the receiver),
any other token finishes the expression at the ).
• Method call vs. standalone expression vs. assignment. The dot on the second to-
ken after an identifier or this distinguishes a method call from a standalone P20 (this) or
P31 (<Var>) expression, and likewise separates the method-call statement (P19) from the
assignment statement (P17, identifier then=).

<!-- PDF page 21 -->

3.3. STATIC SEMANTICS 11
• Declarations vs. statements in a body. Inside a method or constructor body, the bound-
ary between the leading (<VarDecl>)* and the trailing (<Stmt>)+ is itself an LL(2) disambigua-
tion: the parser peeks past the first token of each candidate line — an identifier followed by
another identifier opens a <VarDecl> (type then name), an identifier followed by= opens an
assignment <Stmt>, and a keyword (return / if / while / break / ;) opens a non-assignment
<Stmt>.
3.3 Static semantics
3.3.1 Types
LO-3’s types comprise the three primitive types from LO-2 (int, bool, String), the special return
type void for methods that return no value, and class types named by user-declared classes (P36).
Two class types are equal if and only if they are syntactically the same name. There is no subtype
relation among class types in LO-3 — LO-4 introduces it via extends.
3.3.2 Class declarations
A <ClassDecl> introduces a class with three pieces:
1. The field list, in parentheses, declares the class’s instance state. Each <VarDecl> introduces
one or more fields of a given type. Field names must be unique across the entire field list of
a single class.
2. The constructor list, optionally in brackets, declares one or more explicit constructors. If the
bracket section is omitted, the class has an implicit constructor whose parameter list matches
the field list and whose body assigns each parameter to the same-named field. If the bracket
section is present, it must contain at least one constructor — empty brackets are a syntax
error. When constructors are explicit, no implicit constructor is generated.
3. The method list, in braces, declares the class’s instance methods. Method names must be
unique within a class — LO has no method overloading.
A constructor declaration’s identifier must equal the enclosing class’s name. Multiple construc-
tor declarations within one class are permitted but must have distinct arities — LO disambiguates
constructors by parameter count alone, not by parameter types.
3.3.3 Name resolution
Inside a method or constructor body, an identifier is resolved by checking, in order: the local
variables of the enclosing method or constructor, the formal parameters of the enclosing method
or constructor, and the fields of the enclosing class. The first match wins; there is no shadowing
diagnostic, but local-variable names may not duplicate formal-parameter names within the same
scope. A local variable may be declared either at the top of the method or constructor body (the
leading (<VarDecl>)* sequence) or at the top of any nested <Block> — the if/while bodies — which
the grammar also opens with a (<VarDecl>)* sequence. LO has flat per-body scoping: a <VarDecl>
inside a block does not introduce a block-local scope; it is hoisted to the enclosing method or
constructor, visible throughout it, and subject to the same no-duplicate-with-formals rule. (This
is why a name declared in a block is in scope after the block closes.)

<!-- PDF page 22 -->

12 CHAPTER 3. LIVEOAK-3 REFERENCE
In a method-call expression <ObjName> . <MethodName>(...) (P23), the receiver is one of three
forms: a <Var> (resolved as a variable per the name-resolution order above), the keyword this (the
current method’s enclosing-class instance), or a parenthesized expression ( <Expr> ) whose inner
<Expr> must have a class-typed static type. In each case, the method is looked up in the class
given by the receiver’s static type. LO has no class-level methods (Java’s static), so the receiver
is always an instance — never a class name.
A new <ClassName>(...) expression (P22) resolves the class name in the class table and selects a
constructor by arity. The actual-argument list must have arity matching exactly one of the class’s
constructors (implicit or explicit), and each actual must be compatible with the corresponding
formal’s type.
The expression this is well-formed only inside a method body or constructor body; its type is
the enclosing class. The expression null has no inherent type; it is assignment-compatible with any
class type, and its type at any use site is determined by surrounding context.
3.3.4 Well-formedness
The conditions a well-formed LO-3 program must satisfy, beyond the grammar:
Every declared class name is unique. Every field name within a class is unique. Every method
name within a class is unique. Constructors within one class have distinct arities. Field types and
method return types are well-formed types — primitive, void (methods only), or the name of a
declared class. Constructor formals and method formals have well-formed non-void types.
A method body whose method has return type T (where T ̸= void) must reach a return <Expr>;
along every control path, with <Expr> of type compatible with T. A method with return type void
must contain no return statement (the language has no return; form); it exits by completing its
body — control runs off the end of the last statement and returns to the caller, yielding no value.
A constructor body must contain no return statement and likewise exits by completing its body.
A constructor’s optional first statement may be a this(<Actuals>) delegation, which must re-
solve to a different constructor of the same class, selected by arity. Because the implicit constructor
exists only when no explicit constructor is declared (§3.2), a class with a single explicit constructor
has no other constructor to target: a this(...) whose arity matches no other constructor is E_
DELEGATION_ARITY_MISMATCH, and a this(...) that would resolve to its own constructor is a one-node
cycle, E_DELEGATION_CYCLE. A usable this(...) therefore requires at least two explicit constructors
of distinct arities. A constructor body may be a delegation alone (the delegation-only constructors
in §5.3 are well-formed), declarations and statements, or both, but it must be non-empty — an
empty constructor body (no delegation and no statement) is a compile error. (Method bodies, by
contrast, always require at least one statement.)
A method-call statement (P19, <ObjName> . <MethodName>(<Actuals>?) ;) is well-formed only
when the invoked method’s return type is void; invoking a non-void method as a bare statement
— discarding its result — is E_NONVOID_CALL_AS_STATEMENT. Symmetrically, a call to a void method
yields no value and may appear only as a call statement: a void call used in expression or value
position (an actual argument, an operand, an assignment right-hand side, or a return expression)
is E_VOID_CALL_IN_EXPRESSION.
Within a constructor body, if a this(<Actuals>); delegation is present, it must be the first
statement. The actuals must match the arity of another constructor in the same class. Constructor
delegation chains must be acyclic — no constructor may transitively delegate to itself.
Assignment via the bare-identifier form <Var> = <Expr>; (P17) is well-formed only when the
bare identifier resolves to a field, formal parameter, or local variable; in all cases the assigned
expression’s type must be compatible with the resolved variable’s declared type. A null literal is

<!-- PDF page 23 -->

3.4. DYNAMIC SEMANTICS 13
compatible with any class-typed target. A class-typed expression is not compatible with a primitive-
typed target, and vice versa.
The receiver in a method-call expression must have a declared class type (not null literally —
the type checker tracks null’s context; not a primitive). The this-as-receiver form is well-formed
in any method-body or constructor-body context, where the enclosing class’s type is the receiver’s
type.
The class names Main, Input, Output, and String are reserved (see §4.6). A user-defined class
declaration that uses any of these names is a compile error — for Main/Input/Output (reserved
identifiers) at name resolution, and for String (a type keyword, which cannot stand in <ClassName>
position) at parse time. The variable names in, out, and err are reserved at program scope; a
user declaration of a field, formal parameter, or local variable with any of these names is a compile
error.
3.4 Dynamic semantics
3.4.1 Object allocation and construction
The expression new C(<Actuals>) evaluates as follows. The actuals are evaluated left-to-right to
values. (Left-to-right order is normative and observable here and in every actual-argument list: an
actual may be a read expression such as in.read_int(), and reads consume input in evaluation
order.) Then the runtime allocates a new heap object of class C via lo_alloc(class_C_descriptor),
which initializes the object’s fields to their type-defaults (zero for int, false for bool, the empty
string for String, null for class types). Control then enters the constructor selected by arity, with
this bound to the new object and the formals bound to the actuals. When the constructor body
(and any constructor it delegates to) completes, the value of the new expression is a reference
to the newly allocated, initialized heap object — this reference is what gets assigned, passed,
or used as a receiver.
In a class with no explicit constructor section, the implicit constructor’s body is conceptually
this.field_1 = formal_1; this.field_2 = formal_2; ...; for each field in declaration order. In a
class with an explicit constructor section, the selected constructor’s body runs as written.
3.4.2 Constructor delegation
A constructor body whose first statement is this(<Actuals>); first evaluates the delegation actuals,
then invokes the same-class constructor of matching arity — necessarily a different constructor,
since a constructor may not delegate to itself (a one-node cycle, rejected per §3.4) — on the
same object (no new allocation), then continues with the rest of its own body after the delegated
constructor returns. The delegation is a simple call; the delegated constructor sees the same this
reference and is responsible for whatever initialization it implements.
3.4.3 Method invocation
The expression r . m(<Actuals>) evaluates the receiver r to a reference, then evaluates the actuals
left-to-right. The receiver r is an <ObjName> — a variable identifier, the keyword this, or a paren-
thesized expression ( <Expr> ) evaluated in the usual way; in all three cases the runtime value is
an object reference. If the receiver is null, the runtime aborts with a null-pointer error — LO-3
has no exception mechanism. Otherwise the method m is located in the receiver’s class (LO-3 has

<!-- PDF page 24 -->

14 CHAPTER 3. LIVEOAK-3 REFERENCE
no inheritance, so the lookup is direct), this is bound to the receiver, formals are bound to actuals,
and the body runs. The result of the call is the value returned by the body.
The this-as-receiver form this . m(<Actuals>) is the canonical way for a method to invoke
another method of its own class. It binds the new method invocation’s this to the same object the
enclosing call is operating on; the runtime never aborts on this form (the receiver this is never null
inside a method or constructor body).
Method dispatch in LO-3 is direct — the method to invoke is fully determined at compile time
once the receiver’s static type is known. LO-4’s introduction of inheritance changes this to virtual
dispatch via vtables; in LO-3, the absence of inheritance means a class’s method table is consulted
only to resolve the address.
3.4.4 Field access
Reading a field via the bare identifier form <Var> (P31), where the identifier resolves to a field,
fetches the field from this. Writing a field via <Var> = <Expr>; (P17), where the identifier resolves
to a field, stores into this. There is no direct external field access — obj.field is not an expression
form in LO-3 — so all field interaction goes through method calls or through the implicit this
inside method bodies.
3.4.5 null and this
The literal null evaluates to a distinguished null reference. Method invocation on null aborts.
Field access from a null this cannot occur because this is never null — a method is reached only
via a non-null receiver.
The expression this evaluates to the current receiver. Inside a constructor body, this is bound
to the newly-allocated object whose construction is in progress; the object’s fields hold their type-
defaults at the moment the body begins, and gain meaningful values as the constructor (and any
delegated constructor) assigns to them.
3.4.6 Program execution and the standard preamble
An LO program executes in three stages: runtime initialization, entry-method invocation, and
runtime teardown. Two conventions support this.
Entry point: int Main.main(). Every LO program must declare a class named Main with
a no-arg method int main() (declared directly on Main; main may not be inherited from another
class). Main must also have a zero-arg constructor — either the implicit constructor for an empty
field list Main () { ... }, or an explicit zero-arg constructor declared in the [ ] bracket section.
The Main class must not appear in any extends clause and must not itself extend any class (LO-4
enforcement; LO-3 has no inheritance). A program that fails to declare a conforming Main class is
a compile error.
The compiler synthesizes a C-level main function (or the WASM module’s start function) that,
conceptually, executes:
int main(int argc, char** argv) {
lo_runtime_init();
Object* m = lo_alloc(&class_Main_descriptor);
// run Main's zero-arg constructor on m
int rv = m->main(); // direct dispatch
lo_runtime_shutdown(); // optional on native

<!-- PDF page 25 -->

3.4. DYNAMIC SEMANTICS 15
return rv;
}
The integer returned by Main.main() becomes the program’s exit status. The synthesized wrap-
per is not visible LO code; it lives in codegen output. Programs may also terminate with a nonzero
exit code by aborting through a runtime mechanism (e.g., a failed cast in LO-4 — see the LiveOak-4
Reference chapter §4.4 and the Runtime ABI chapter §3.8 for the documented abort exit codes).
Standard preamble: two synthetic classes and three pre-bound names. The compiler
injects, before any user code, two synthetic class definitions:
class Input ( ) {
int read_int() { /* lowered to lo_read_int() */ }
bool read_bool() { /* lowered to lo_read_bool() */ }
String read_string() { /* lowered to lo_read_string() */ }
bool eof() { /* lowered to lo_eof() */ }
}
class Output ( ) {
void print_int(int n) void print_bool(bool b) void print_string(String s) void println() { /* lowered to lo_print_int(n) */ }
{ /* lowered to lo_print_bool(b) */ }
{ /* lowered to lo_print_string(s) */ }
{ /* lowered to lo_println() */ }
}
The bodies are not parsed from text; codegen recognizes each method name and emits a direct
call to the corresponding runtime ABI entry point (the Runtime ABI chapter §3.7). To student
code, Input and Output look like normal LO classes: they have methods, their methods can be called,
references can be passed as actuals or held in fields. The split into two classes lets the type system
catch role mismatches statically — in.print_int(...) and out.read_int() are compile errors (E_
UNKNOWN_METHOD per the Error-Code Vocabulary chapter) rather than runtime surprises.
Three pre-bound names are injected at program scope, initialized by the synthesized wrapper be-
fore Main.main() is called. These are the only program-scope variables in LO. The language
has no global-variable declarations (LiveOak-2 chapter §3.3); in, out, and err are the deliberate,
closed set of exceptions — pre-declared in a scope enclosing every body (they are reserved names,
so user code cannot redeclare them):
Input in; // bound to a singleton Input instance reading from stdin
Output out; Output err; // bound to a singleton Output instance writing to stdout
// bound to a singleton Output instance writing to stderr
Every method body and constructor body sees these three names as if they were pre-declared
in an enclosing scope. Student code uses them directly:
class Main ( ) {
int main() {
out.print_string("hello, world");
out.println();
return 0;
}
}

<!-- PDF page 26 -->

16 CHAPTER 3. LIVEOAK-3 REFERENCE
User code may pass out, err, or in as actuals to methods that take Output or Input formals
— useful for logging utilities that take a sink as a parameter (void log(Output sink, String msg)
callable with either out or err). The synthesized wrapper is the only code that instantiates Input
and Output; user code never writes new Input() or new Output(), and these classes are not extensible
in LO-3 (LO-4 retains this — see the LiveOak-4 Reference chapter §3.1 on extensibility).
Read semantics. The four Input methods consume stdin as follows:
• read_int() reads the next integer token, skipping leading whitespace, and aborts on end-of-
input (exit 111) or a malformed token (exit 110).
• read_bool() reads the next whitespace-delimited token and accepts true or false; anything
else aborts (exit 112).
• read_string() reads up to the next newline; the newline is consumed but excluded from
the returned string. It returns the empty string on immediate end-of-input — use eof() to
disambiguate end-of-input from a blank line.
• eof() returns true iff stdin is at end-of-input without consuming any bytes.
eof() is a robust loop guard for line-oriented reading — while ( ! eof() ) { s = read_
string(); … } terminates cleanly because read_string consumes its trailing newline. For token
reading (read_int / read_bool) it is not a robust guard alone: eof() consumes no bytes and the
token reads skip leading whitespace, so any trailing whitespace (a final newline) leaves eof() re-
porting not-at-end after the last token, and while ( ! eof() ) { read_int(); } reads once more
and aborts (exit 111). For token input, read an explicit count first (read n, then n values) or use
input of known exact length.
On WASM, the read functions become host-provided imports analogous to the print functions,
wired by the test harness to whatever input source it uses. The abort exit codes are documented
in the Runtime ABI chapter §3.7 and §3.8.
Reserved names recap. The class names Main, Input, Output, and String are reserved (§3.4);
a user declaration of any of these is a compile error. The variable names in, out, and err are
reserved at program scope; a user declaration of any of these as a field, formal, or local is a compile
error.
The preamble does not appear in the source file the student writes. It is treated as if it preceded
the first user class in the program text, with the same scope and resolution rules as any user class.
References to Input or Output from user code resolve to the preamble classes; references to in, out,
err resolve to the pre-bound instances.
3.5 Worked examples
3.5.1 The implicit constructor
The simplest class shape has fields and methods only, relying on the implicit constructor:
class Point ( int x; int y; ) {
int getX() { return x; }
int getY() { return y; }
}
new Point(3, 4) allocates a fresh Point, runs the implicit body this.x = 3; this.y = 4;, and
returns the new object. There is no other constructor; new Point() is an arity mismatch and a
compile error.

<!-- PDF page 27 -->

3.5. WORKED EXAMPLES 17
3.5.2 An explicit constructor
When initialization needs computation, an explicit constructor replaces the implicit one:
class Counter ( int count; ) [
Counter(int initial) {
count = ((initial < 0) ? 0 : initial);
}
] {
int get() { return count; }
void increment() { count = (count + 1); }
}
Here the constructor clamps the initial value to be non-negative. new Counter(5) and new
Counter(~3) both produce a counter starting at zero or above.
3.5.3 Multiple constructors with delegation
The bracket form generalizes naturally to several constructors:
class Range ( int low; int high; ) [
Range() {
this(0, 100);
}
Range(int n) {
this(0, n);
}
Range(int lo, int hi) {
low = lo;
high = hi;
}
] {
int width() { return (high - low); }
bool contains(int v) {
return ((v < high) & ((v = low) | (low < v)));
}
}
Three constructors, distinguished by arity. The zero- and one-argument forms delegate to the
two-argument form, which does the actual field initialization. A call new Range() chains through
Range() → Range(0, 100) → Range(0, 100) runs its body. Delegation actuals are evaluated against
the delegating constructor’s formals; in the two examples above the actuals are constants, but they
can be any expression in scope.
3.5.4 A class without fields
Empty field parens are permitted:
class Greeter ( ) {
String hello(String name) {
return ("Hello, " + name);
}
}
The implicit constructor takes zero arguments. new Greeter() produces an instance.

<!-- PDF page 28 -->

18 CHAPTER 3. LIVEOAK-3 REFERENCE
3.5.5 Self-method calls via this
A method invokes another method of its own class through this:
class Accumulator ( int total; int count; ) [
Accumulator() {
total = 0;
count = 0;
}
] {
void add(int x) {
total = (total + x);
count = (count + 1);
}
int average() {
if ( (count = 0) ) { return 0; }
else { return (total / count); }
}
String report() {
out.print_string("sum = ");
out.print_int(total);
out.print_string(", avg = ");
out.print_int(this.average());
out.println();
return "ok";
}
}
Inside report, the call this.average() invokes the average method on the same object — the
receiver is the keyword this. The dispatch is direct (no virtual lookup in LO-3); the runtime
never aborts on this form, because this is never null inside a method body. The out reference is a
pre-bound preamble name (see §4.6); no instantiation is needed.
3.6 What LO-3 does not include
LO-3 is the foundation of LO’s object-oriented surface; it is deliberately spare. The following are
deferred:
Inheritance. Classes are independent; there is no extends, no super, and no subtype relation
among class types. LO-4 adds single inheritance with extends, statement-level super(...) in
constructors, and super.m(...) in methods.
Casts and runtime type tests. LO-3 has no cast expression and no instanceof. LO-4 adds both,
restricted to class types in a subtype relation.
Class-level (static) methods, abstract methods, interfaces, and visibility modifiers. Out of scope
at every LO level through LO-4. Some of these can appear in LO-5 features.
Field access from outside the class. LO has no obj.field expression form. State is exposed via
getter and setter methods. This is consistent across all LO levels.
Method overloading. Two methods with the same name in one class is a compile error. The
constructor-arity mechanism is the only form of name overloading in LO, and it applies to construc-
tors only.
Direct method-call chaining without parens. P23’s receiver <ObjName> admits identifiers, this,
and any parenthesized expression ( <Expr> ). Through the parenthesized form, the receiver can

<!-- PDF page 29 -->

3.7. RELATIONSHIP TO THE OTHER COURSE DOCUMENTS 19
effectively be any expression — but chains of method calls require explicit parens around each
intermediate, matching how every other compound expression in LO carries parens (P25, P26, P27,
P28). a.foo().bar() is a syntax error; (a.foo()).bar() is the LO-style form. The grammar has no
direct left-recursion through P23. LO-4 retains the same shape.
Generics, sum types, closures, exceptions, async, reflection, and value types. These are LO-5
capstone-feature territory; teams that pick them extend LO-4 with one such feature.
3.7 Relationship to the other course documents
The runtime ABI in the Runtime ABI chapter specifies the object header (16 bytes on 64-bit), the
class descriptor format, and the entry points (lo_alloc, lo_string_*, lo_print_*, lo_read_*, lo_eof,
etc.) that an LO-3 program’s compiled output calls. The shadow-stack discipline applies to LO-3
method bodies that hold pointer-typed values across calls, just as it does for LO-2. The Input and
Output standard-preamble classes (§4.6) lower their method bodies to the corresponding lo_read_
* / lo_eof and lo_print_* / lo_println entry points; the Main.main() entry-point convention is
implemented by the synthesized C-level main wrapper that codegen emits, which calls lo_runtime_
init / lo_runtime_shutdown and reads the LO main()’s int return as the program’s exit status.
The architecture reference in the Native x86-64 Back End chapter defines the x86-64 subset
that native codegen emits; LO-3 codegen is the simplest test of that target, since LO-3 produces
no inheritance, casts, or vtable virtual dispatch.
LO-4 is specified in the LiveOak-4 Reference chapter as an additive extension of this document.
Every well-formed LO-3 program is a well-formed LO-4 program with identical semantics.
