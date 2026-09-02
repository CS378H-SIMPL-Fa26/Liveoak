# LiveOak-4 reference

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 30–40.

<!-- PDF page 30 -->

Chapter 4
LiveOak-4 Reference
LiveOak-4 extends LO-3 with single inheritance, statement-level super(...) in constructors,
super.m(...) in methods, downcasts with runtime check, and the instanceof type-test expres-
sion. It is the inheritance level of LiveOak. Every well-formed LO-3 program is a well-formed LO-4
program with identical semantics; this document specifies only the additions.
The design priorities for LO-4 follow from the course’s pedagogical aims. Inheritance is taught as
the canonical OOP mechanism, but with deliberately restrictive rules — invariant method overrides,
no field shadowing, and explicit super(...) calls — that prioritize clarity over expressiveness.
Subtype relations form a forest (no implicit root class), and the language has no abstract methods,
no visibility modifiers, and no method overloading. Students who want any of those write them in
LO-5 as part of a capstone feature.
4.1 What LO-4 adds over LO-3
The additions, in order from most to least visible:
A class declaration may carry an optional extends <ClassName> clause naming a parent class.
The class then inherits the parent’s fields and methods.
Inside an explicit constructor body, the optional first statement may be super(<Actuals>);,
invoking the parent class’s constructor selected by arity. A class with extends is required to declare
an explicit constructor section — there is no implicit constructor for inheriting classes. The first
statement of every constructor in an inheriting class must be either super(...) or this(...). This
rule is what guarantees initialization order: every construction of an inheriting object runs exactly
one constructor at each level of the hierarchy, parent-portion first — a this(...) chain stays within
the class until some constructor issues the mandatory super(...), so there is no path on which the
parent’s fields escape initialization. (Java has the same rule with an implicit default super(); LO
makes the call explicit.)
Inside a method body, the new expression super . <MethodName>(<Actuals>) invokes the parent
class’s method by that name, statically dispatched (no virtual lookup). When the immediate
parent does not declare the method directly, the lookup walks up the inheritance chain to the
nearest ancestor that does — matching the receiver’s effective method set as defined in §3.3.
A new expression form ( ( <Type> ) <Expr> ) — a cast — narrows or widens an expression’s
static type to a class type, with a runtime check on narrowing. A new expression form ( <Expr>
instanceof <ClassName> ) evaluates to a Boolean value indicating whether the expression’s runtime
class is the named class or one of its descendants.
Method overrides are invariant: an overriding method must have exactly the same parameter
20

<!-- PDF page 31 -->

4.2. GRAMMAR DIFF AGAINST LO-3 21
types and return type as the overridden method. Field shadowing is forbidden: a class’s field-list
may not redeclare a name that is a field in any ancestor.
4.2 Grammar diff against LO-3
LO-4’s grammar changes are part of the single normative grammar (the Grammar part of the
combined reference) and are not restated here — in the grammar they appear via the per-level
modified marker on <ClassDecl> and added markers on the new productions. The notes below
summarize them; productions are cited by their stable number and link to the grammar in the
combined PDF.
LO-4 modifies one production and adds four:
• P4 (<ClassDecl>) — modified. It grows by an optional extends <ClassName> clause between
the class name and the field-parens — the lone modification.
• P6 — super(...) delegation. P6 holds the super(...)-delegation constructor form; the
this(...)-delegation form (P5) carries over from LO-3 unchanged, a constructor’s optional
first statement being either a this(...) or a super(...) delegation.
• P29 / P30 — cast and instanceof. P29 holds the cast expression and P30 holds instanceof.
• P48 — super as a receiver. P48 adds super as an <ObjName>, which composes with
the existing receiver production P23 (<Expr> → <ObjName> . <MethodName>(...)) to yield the
super.m(...) invocation — LO-4 introduces no dedicated super-method production. Note
that super is a receiver form only, not an expression: it cannot be assigned, passed, returned,
or itself qualified, so there is no super.super.m(...) — the grammar has no production that
derives it.
The four additions all occupy slots that were empty in LO-3, and the instanceof and super
keywords join the language’s reserved words.
Parsing note (LL(2)). The grammar remains LL(2); a first-time reader can skip this para-
graph. The new forms each resolve within the existing two-token lookahead:
• The extends keyword distinguishes the optional parent-class clause from the field-parens by
one-token lookahead.
• The super keyword inside a constructor body distinguishes the super-delegation from the
this-delegation by one-token lookahead.
• The cast and instanceof forms are recognized inside expressions via existing parenthesization
rules: the tokens (, (, type-or-keyword, ), expression, ) form the cast pattern, while (, expres-
sion, instanceof, <ClassName>, ) is instanceof. (Syntactically the token after instanceof is
an identifier — <ClassName> → <Identifier>, P44; that it names a declared class is a semantic
check, E_UNKNOWN_CLASS.)
The method-call receiver production is P23 (<Expr> → <ObjName> . <MethodName>(...)); its
<ObjName> gains a super alternative in LO-4 (P48) on top of LO-3’s <Var> | this | ( <Expr> )
(P46 / P47 / P49). Cast results, conditional expressions, and other complex <Expr> forms can
be used as method-call receivers via the parenthesized form: (((Cat) a)).purr() works through
<ObjName> → ( <Expr> ) (P49) with the inner expression being the cast (P29). The grouping is
doubled because the cast ( (Cat) a ) already carries its own outer parens (P29) and P49 adds
the receiver parens around it; for readability the binding-heavy style is usually preferable here —
Cat c; c = ( (Cat) a ); c.purr();. LO-4 preserves that LO-3 binding style for cases where the
intermediate value is referenced more than once; the parens form is for one-shot uses.

<!-- PDF page 32 -->

22 CHAPTER 4. LIVEOAK-4 REFERENCE
4.3 Static semantics
4.3.1 The subtype relation
The extends clause introduces a binary relation among class types. Write C ≤ P when class C
directly extends class P, and define <: as the reflexive-transitive closure of ≤. Then T1 <: T2 reads
“T1 is a subtype of T2.” Some authors call this the “is-a” relation.
The relation is a forest, not a tree: classes that declare no extends clause are roots, and there
can be many such roots in a program. A class type’s ancestors are the classes reachable by following
parent links upward (transitively); its descendants are the classes reachable by following child links
downward.
A class declaration that names itself or any of its descendants as its parent is a compile error
— no inheritance cycles. The subtype relation extends to primitive types only as the identity (int
<: int, bool <: bool, String <: String); there is no subtyping between primitive types and class
types in either direction.
String is not extensible. A class declaration of the form class C extends String { ... } is
a compile error, just as a class declaration that names a primitive type as its parent would be.
Because the type names (int, bool, String, void) are keywords rather than <ClassName>s, this is
rejected by the parser (E_RESERVED_KEYWORD_AS_IDENTIFIER), not by a later inheritance check. String
is treated as a primitive-equivalent for typing purposes even though it is pointer-backed at runtime;
the inheritance machinery does not extend to it. Teams that want subtypes of String for an LO-5
capstone (e.g., interned strings, ropes, encoded strings) introduce them as separate class hierarchies,
not as String descendants.
4.3.2 Assignment compatibility
A value of type T1 is assignment-compatible with a target of type T2 if T1 <: T2. The rules are
unchanged from LO-3 for primitive types; for class types, assignment compatibility now follows the
subtype relation rather than requiring exact type name equality.
null remains assignment-compatible with any class-typed target, by special rule. There is no
covariance or contravariance at function boundaries — actual arguments must be subtypes of the
corresponding formal types, and the return value’s static type is exactly the declared return type.
4.3.3 Inheritance of fields and methods
A class’s effective fields are the union of its own field-parens declarations with the effective fields
of its parent (if any). The order of fields in memory is parent-first, child-second; this matches the
layout assumption in the Runtime ABI chapter that allows a <Parent>-typed pointer to read parent
fields without recomputing offsets.
A class’s effective methods are its own method declarations together with any inherited methods
that are not overridden. A method m in class C overrides a method m in class P (where C <: P) if
and only if both methods have the same name and the same parameter list and the same return
type. Same name with different signature is a compile error — LO has no method overloading and
same-name-different-signature is not a permitted distinction. Same name with same signature in
two unrelated classes (no subtype relation) is permitted; they are independent methods.
For the super.m(...) form (P23 with the receiver <ObjName> → super, P48) inside a method of
class C whose static parent is P, the lookup proceeds in P’s effective method set: it finds m either as a
method directly declared on P or as a method inherited from some ancestor of P. The first declaring
ancestor walked from P upward is the target. If no ancestor of C declares m, the super.m(...)

<!-- PDF page 33 -->

4.3. STATIC SEMANTICS 23
form is a compile error. This check is sound because LO compilation is closed-world: the whole
program is compiled at once, every class in the hierarchy is visible to the compiler, and no class
can be added after compilation — so “no ancestor declares m” is decidable, not an open-world
approximation. The dispatch is static at the chosen target — see §4.1.
The field-shadowing prohibition is a static check: if class C extends P (transitively), no name in
C’s field-parens may equal any name in P’s effective fields. Method overriding is the only form of
inheritance-time hiding the language permits.
4.3.4 Constructors and inheritance
The earlier-stated rule that an inheriting class must declare an explicit constructor section is en-
forced as follows: if class C extends P { ... }, then C’s declaration must include a [ ... ] bracket
section with at least one constructor, and omitting it is a compile error.
Inside a constructor of an inheriting class, the first statement must be either super(<Actuals>);
or this(<Actuals>);. If super, the actuals’ arity must match exactly one of the parent’s construc-
tors and types must be assignment-compatible. If this, the actuals’ arity must match a different
constructor of the same class (the no-cycles rule from LO-3 carries over). The super/this choice is
exclusive and the delegation is the optional first statement — both are enforced by the grammar
(P5 for this, P6 for super; the delegation is a single optional prefix, not a statement form). A con-
structor body with two delegations, or a delegation that is not the first statement, therefore fails
to parse — E_DELEGATION_BOTH_SUPER_AND_THIS and E_DELEGATION_NOT_FIRST_STATEMENT are parse-
phase errors, not later semantic checks.
A constructor of a non-inheriting class may begin with this(...) (delegation to a sibling
constructor) or proceed directly to <Body>, exactly as in LO-3. It may not contain super(...),
since there is no parent.
Within a constructor body, this is an expression of the constructor’s class type. The earlier rule
from LO-3 that this may be used freely in the body remains; the value of this after a super(...)
call has the parent’s portion fully initialized but the current class’s own fields still at their type-
defaults (zeroed) until the body’s assignments execute.
4.3.5 Casts
The cast expression ( ( <Type> ) <Expr> ) is well-formed under the following conditions: <Type>
must be a class type — primitive casts are not permitted; <Expr> must have a class-typed static
type; and one of the static types must be a subtype of the other (i.e., either Type <: S or S <: Type,
where S is the static type of <Expr>). Sibling casts — between unrelated class types or between
classes whose only relationship is via a common ancestor — are compile errors. Students who need
to cast across the hierarchy first cast up to the common ancestor, then down to the desired type.
The static type of a cast expression is <Type>. The expression’s runtime semantics depend on
which way the cast goes (see §4.4).
4.3.6 instanceof
The expression ( <Expr> instanceof <ClassName> ) is well-formed when <Expr> has a class-typed
static type and <ClassName> is a class declared in the program. Unlike cast, instanceof does not
require a subtype relation between the two — it is permitted for any pair of class types and
simply returns false at runtime when the relation does not hold. The static type of an instanceof
expression is bool. The expression (null instanceof T) evaluates to false for any T.

<!-- PDF page 34 -->

24 CHAPTER 4. LIVEOAK-4 REFERENCE
4.4 Dynamic semantics
4.4.1 Vtables and method dispatch
Each class has a virtual method table (vtable) generated by codegen, laid out so that an inherited
method shares its parent’s vtable slot index. The vtable is part of the class descriptor (see the
Runtime ABI chapter §2.1 — the vtable and vtable_size fields). When a method m is overridden
in a child class C, C’s vtable holds a pointer to C.m at the same slot index that P’s vtable holds P.m.
New methods declared in C (not overrides) get fresh slots appended after the inherited slots. A
method that C inherits without overriding occupies the same vtable slot in C’s vtable as in P’s, and
the slot’s function-pointer value is the inherited implementation — typically a pointer to the same
code as P’s slot.
Method invocation r . m(<Actuals>) looks up m at compile time to determine its slot index in
the receiver’s static class’s vtable. At runtime, the receiver’s class descriptor is read from the object
header, the descriptor’s vtable is indexed, and the resulting function pointer is called. This is the
standard single-inheritance vtable mechanism.
Direct super.m(<Actuals>) invocation does not go through the vtable. The compile-time lookup
walks the static parent chain from C’s immediate parent upward, looking for the nearest declaration
of m (per §3.3). The chosen target’s function symbol is emitted as a direct call — bypassing the
vtable and any further child overrides. This matches the behavior of super.m() in Java and is the
key to writing recursive overrides that delegate to their parent’s implementation. The walk happens
entirely at compile time; the runtime sees only a direct call to a known function address.
4.4.2 Constructor chains
Object construction with inheritance proceeds as follows. The expression new C(<Actuals>) allo-
cates a new heap object via lo_alloc(class_C_descriptor) — the allocation reflects C’s full instance
size, including the parent-portion. All fields are zero-initialized to their type-defaults (per LO-3
§4.1: zero for int, false for bool, the empty string for String, null for class types). Control then
enters the matching constructor of C with this bound to the new object.
If the constructor’s first statement is super(<Actuals>);, the actuals are evaluated, and the
parent’s matching-arity constructor is invoked on the same this object. The parent constructor
may itself contain a super(...) call, recursing to a root of the class hierarchy forest. After the
parent’s constructor returns, the current constructor’s body continues from the statement after the
super(...) call.
Note that a constructor is not obliged to assign every field: a constructor body (at any level)
may leave some or all of its class’s own fields untouched, in which case those fields simply keep the
type-defaults the allocation gave them. In particular, it is possible for an object’s inherited fields
— or all of its fields — to never change from their default values over the object’s lifetime.
If the constructor’s first statement is this(<Actuals>);, the actuals are evaluated and the named
sibling constructor runs on the same this. The sibling’s first statement is in turn super(...) or
this(...) per the rules; eventually the chain reaches a constructor that calls super(...) (or, in
non-inheriting cases, runs its body directly). Construction of an inheriting class is complete when
control returns from new C(...) after every step of the chain has executed.
4.4.3 Field access in inherited classes
Field reads and writes via the bare-identifier form (P31 / P17) resolve to the field’s declared offset
in the object layout. Because the layout is parent-first, child-second, an inherited field has the

<!-- PDF page 35 -->

4.4. DYNAMIC SEMANTICS 25
same offset in C instances as it has in P instances — which is what makes a P*-typed pointer to
a C instance read parent fields correctly. The “no field shadowing” rule guarantees that a bare
identifier’s resolution to a particular field is unambiguous: there is exactly one field with that name
visible in any given class.
4.4.4 Cast at runtime
For a cast (T)e where e’s static type is T':
If T' <: T (upcast), no runtime check is needed — the value’s runtime class is necessarily a
subtype of T. Codegen treats this as an identity operation.
If T <: T' (downcast), a runtime check is required. Let v be the value of e and let R be v’s
runtime class — necessarily a subtype of the static type T', but not necessarily of T. The runtime
call lo_cast_check(v, &T_descriptor) (from the Runtime ABI chapter §3.5) walks the parent chain
starting at R: if T is R itself or an ancestor of R (that is, R <: T), the cast succeeds and its value is
v, the same reference, now statically typed T. Otherwise the runtime aborts. The walk is over the
runtime class’s ancestors, which is why it can succeed even though T sits below the static type T'
in the hierarchy.
A cast applied to null always succeeds and produces null typed as the target. The runtime
check treats null as a special case before walking class descriptors — lo_cast_check(null, &T_
descriptor) returns null rather than aborting, consistent with null’s assignment-compatibility
with any class-typed target.
On the abort path, the runtime writes the message
lo_cast_check: cannot cast <runtime-class> to <target-class>
to standard error, where <runtime-class> and <target-class> are read from the involved class
descriptors’ name fields. On native (x86_64-linux), the runtime exits with status code 101, match-
ing Rust’s default panic exit. On WASM (wasm32-unknown-unknown), the runtime executes an
unreachable instruction, which the host test harness catches and reports as an abort. LO-4 has no
exception mechanism, so abort is the only failure mode; a program that wishes to avoid the abort
tests the cast with instanceof first (see §4.5).
4.4.5 instanceof at runtime
The expression (e instanceof T) evaluates e to an object reference, then calls lo_instanceof(obj,
&T_descriptor) (the Runtime ABI chapter §3.5). The runtime returns true if obj is non-null and
its runtime class is T or a descendant of T; false otherwise. A null receiver yields false directly;
the runtime does not abort.
The standard idiom for safe downcasting:
if ( ( x instanceof Dog ) ) {
Dog d;
d = ( (Dog) x );
d.bark();
} else { ; }
The instanceof test guards the cast; the cast succeeds because the test established the subtype
relation. The runtime check inside the cast is technically redundant after the test, but the language
does not optimize this away — students aware of the cost may write the cast inside an if chain
accordingly.

<!-- PDF page 36 -->

26 CHAPTER 4. LIVEOAK-4 REFERENCE
4.5 Worked examples
4.5.1 A simple hierarchy
class Animal ( String name; int age; ) [
Animal(String n, int a) {
name = n;
age = a;
}
] {
String getName() { return name; }
String describe() { return (name + " is an animal"); }
}
class Dog extends Animal ( String breed; ) [
Dog(String n, int a, String b) {
super(n, a);
breed = b;
}
] {
String describe() { return ((name + " is a ") + breed); }
String fetch() { return (name + " fetches the ball"); }
}
Three things to note. First, Dog has only one field (breed); name and age come from Animal. The
constructor Dog(String n, int a, String b) takes all three because they’re needed to construct a
Dog, but only b is stored at the Dog level — n and a are forwarded to super(n, a) and stored at the
Animal level. Second, Dog’s describe method overrides Animal’s with the same signature (invariant
override). Third, inside describe, the bare name identifier resolves to the inherited Animal field —
this works because of the no-field-shadowing rule.
A call on a Dog value behaves as expected:
Dog d;
d = new Dog("Rex", 5, "Labrador");
String s;
s = d.describe(); String t;
t = d.getName(); // "Rex is a Labrador"
// "Rex" — inherited from Animal
4.5.2 Calling super in a method override
A common pattern: child’s override calls parent’s version and adds to it:
class Vehicle ( String kind; int speed; ) [
Vehicle(String k, int s) { kind = k; speed = s; }
] {
String describe() {
return ("a vehicle of kind " + kind);
}
}
class Car extends Vehicle ( String color; ) [
Car(int s, String c) {

<!-- PDF page 37 -->

4.5. WORKED EXAMPLES 27
super("car", s);
color = c;
] {
String describe() {
return ((super.describe() + ", color ") + color);
}
}
}
Car’s describe method invokes super.describe() to get the Vehicle-level description, then ap-
pends the color — new Car(90, "red") describes itself as "a vehicle of kind car, color red". The
super.describe() call is statically dispatched — it goes to Vehicle.describe directly, regardless of
any further child class’s override.
4.5.3 Constructor delegation across the hierarchy
Multiple constructors in an inheriting class, with mixed super and this first-statements:
class Shape ( int x; int y; ) [
Shape(int xv, int yv) { x = xv; y = yv; }
] {
int getX() { return x; }
int getY() { return y; }
}
class Square extends Shape ( int side; ) [
Square(int xv, int yv, int s) {
super(xv, yv);
side = s;
Square(int s) {
this(0, 0, s);
Square() {
this(1);
}
}
}
] {
}
int area() { return (side * side); }
Square declares three constructors of arities 3, 1, and 0. The 0-arg form delegates to the 1-arg
form, which delegates to the 3-arg form, which calls super(xv, yv) and then sets the side. new
Square() chains through all four steps.
4.5.4 Cast and instanceof
class Animal ( String name; ) [ Animal(String n) { name = n; } ] {
String describe() { return name; }
}
class Cat extends Animal ( ) [
Cat(String n) { super(n); }
] {

<!-- PDF page 38 -->

28 CHAPTER 4. LIVEOAK-4 REFERENCE
String purr() { return (name + " purrs"); }
class Dog extends Animal ( ) [
Dog(String n) { super(n); }
}
] {
}
String bark() { return (name + " barks"); }
class Describer ( ) {
String describeAndAct(Animal a) {
String s;
s = a.describe();
if ( ( a instanceof Cat ) ) {
Cat c;
c = ( (Cat) a );
s = ((s + ", and ") + c.purr());
} else {
if ( ( a instanceof Dog ) ) {
Dog d;
d = ( (Dog) a );
s = ((s + ", and ") + d.bark());
} else { ; }
}
return s;
}
}
The describeAndAct method takes an Animal and dispatches on its actual class. The cast (
(Cat) a ) is permitted because Cat <: Animal; the runtime check inside the cast succeeds because
the preceding instanceof already established the relation.
A direct ( (Cat) ( (Dog) a ) ) would be a compile error — Cat and Dog have no subtype
relation. To write a cast that crosses the hierarchy, the source must first be widened to a common
ancestor: ( (Cat) ( (Animal) dog_value ) ) compiles (and aborts at runtime, because the actual
class is Dog).
4.5.5 super.m() walking the static chain
A three-level hierarchy where the middle class does not override the method:
class Shape ( ) [ Shape() { ; } ] {
String describe() { return "a shape"; }
class Polygon extends Shape ( int sides; ) [
Polygon(int s) { super(); sides = s; }
}
] {
}
int getSides() { return sides; }
class Triangle extends Polygon ( ) [
Triangle() { super(3); }
] {

<!-- PDF page 39 -->

4.6. WHAT LO-4 DOES NOT INCLUDE 29
String describe() {
return ("a triangle, which is " + super.describe());
}
}
Inside Triangle.describe, the form super.describe() resolves at compile time. The static parent
of Triangle is Polygon. Polygon does not declare describe directly, but its effective method set
inherits describe from Shape. The compile-time walk finds describe at Shape, and codegen emits a
direct call to Shape.describe. A call new Triangle().describe() produces "a triangle, which is
a shape".
If Polygon later acquires its own override of describe, the same super.describe() form in
Triangle would dispatch to Polygon’s version instead — the lookup always finds the nearest declaring
ancestor.
4.5.6 Same-name methods in unrelated classes
A method name shared across classes that have no subtype relation is permitted, with each class’s
method dispatched independently:
class Bird ( String song; ) [ Bird(String s) { song = s; } ] {
String sing() { return (song + " (tweet)"); }
}
class Whale ( String song; ) [ Whale(String s) { song = s; } ] {
String sing() { return (song + " (a low rumble)"); }
}
Bird and Whale both declare a method sing with signature String sing(). They are independent
methods — no override relation, no shared vtable slot, no inheritance involvement. A Bird value
dispatched via bird.sing() reaches Bird.sing; a Whale value dispatched via whale.sing() reaches
Whale.sing. The compiler treats them as distinct methods that happen to share a name.
This is permitted because LO does not have method overloading within a class but does not
require globally unique method names across classes. The shared name imposes no requirement:
nothing constrains the methods to have the same signature, the same return type, or any compatible
semantics. The constraint applies only within a subtype relation, where same-name-same-signature
is the override rule.
4.6 What LO-4 does not include
LO-4 is the inheritance level. The following are not in LO-4 and are either deferred to LO-5
capstone features or omitted from the LO design altogether:
Multiple inheritance. Each class has at most one parent. The “Multiple inheritance with C3
linearization” LO-5 capstone feature relaxes this for teams that pick it.
Abstract classes and methods. Every class is concrete. Every method has a body. A team that
wants abstract methods or interfaces can build them on top of LO-4 in the LO-5 work.
Visibility modifiers. No public, private, or protected. Field access is governed by the LO-3
rule: bare identifiers from inside a class’s own methods, with no obj.field syntax. Inherited fields
are visible in subclass methods because the no-field-shadowing rule guarantees an unambiguous
resolution.

<!-- PDF page 40 -->

30 CHAPTER 4. LIVEOAK-4 REFERENCE
Method overloading. Two methods in one class with the same name (regardless of signature)
is a compile error. The constructor-arity disambiguation is the only form of name-overloading
anywhere in LO and applies only to constructors.
Final classes / methods. No mechanism to forbid further subclassing or overriding. Every class
can be extended; every method can be overridden.
Covariant return types. Overrides must be invariant. A subclass method that wants a more
specific return type must use a different name or wait for an LO-5 feature that introduces variance.
Extending String. See §3.1. String is treated as a primitive-equivalent in the type system and
is not a valid parent in an extends clause.
Generics, exceptions, closures, sum types, async, reflection, value types. All LO-5 capstone-
feature territory.
4.7 Cross-references
The LO-3 reference (the LiveOak-3 Reference chapter) is the authoritative source for everything LO-
4 inherits unchanged: expressions, statements, types, primitive operations, the implicit-constructor
rule for classes without [ ], the field-resolution rule for bare identifiers, the structural shape of class
declarations, the Main.main() entry-point convention, the Input/Output standard-preamble classes
and the pre-bound in/out/err names, and the field-default values for the four LO types.
The runtime ABI in the Runtime ABI chapter defines the ClassDescriptor (with its parent,
vtable, and pointer_offsets fields), the lo_cast_check and lo_instanceof entry points used by
P29 and P30, the cast-failure abort contract (§3.5), and the object header — which is what makes
vtable dispatch a single indirect load through the header’s class-descriptor pointer.
The architecture reference in the Native x86-64 Back End chapter covers the x86-64 instruction
subset that codegen targets; vtable dispatch compiles to two mov loads and an indirect call, all
within the LO subset of the ISA.
The LO-5 capstone features that interact most closely with LO-4’s machinery are documented
in the LO-5 Feature Briefings (a separate course document): multiple inheritance with C3 lin-
earization (relaxes single-parent), reflection (extends ClassDescriptor metadata), monomorphized
and type-erased generics (parameterize class declarations), tagged unions and pattern matching
(alternative to inheritance for sum-of-products data), and stack-allocated value types (a separate
struct discipline alongside classes).
