# Unified grammar

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 12–13.

<!-- PDF page 12 -->

Chapter 1
Grammar (LiveOak-0 through
LiveOak-4)
The normative grammar, unified across levels. Production citations elsewhere link to the precise
per-level tables in Appendix A.
Unified grammar (LiveOak-0 through LiveOak-4)
The 53 production slots are numbered once and stably across all levels; each row shows the LiveOak-
4 form. The columns 0–4 give each production’s status at that level: + added, * modified, • present,
– removed,· absent. The exact per-level grammars (the normative form for any single level) are in
Appendix A.
Id 0 1 2 3 4 Production Comments
P1· · · + • ⟨Program⟩ → (⟨ClassDecl⟩)*
P2· · + – · ⟨Program⟩ → (⟨MethodDecl⟩)*
P3 + •– · · ⟨Program⟩ → ⟨Body⟩
P4· · · + * ⟨ClassDecl⟩ → class ⟨ClassName⟩ ( extends ⟨ClassName⟩)?
Class/subclass
declaration.
( (⟨VarDecl⟩)* )
( [ (⟨ConstructorDecl⟩)+ ] )?
{ (⟨MethodDecl⟩)* }
P5· · · + • ⟨ConstructorDecl⟩ → ⟨ClassName⟩ ( (⟨Formals⟩)? ) { Constructor
declaration.
( this ( (⟨Actuals⟩)? ) ; )? (⟨VarDecl⟩)*
(⟨Stmt⟩)* }
P6· · · · + ⟨ConstructorDecl⟩ → ⟨ClassName⟩ ( (⟨Formals⟩)? ) { ( super ( (⟨Actuals⟩)? ) ; )? (⟨VarDecl⟩)*
(⟨Stmt⟩)* }
Constructor
declaration
calling super-
class construc-
tor.
P7· · + • • ⟨MethodDecl⟩ → ⟨Type⟩ ⟨MethodName⟩ ( (⟨Formals⟩)?
) {
(⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P8 + •– · · ⟨Body⟩ → (⟨VarDecl⟩)* ⟨Block⟩
P9· · + • • ⟨Formals⟩ → ⟨Type⟩ ⟨Identifier⟩ (, ⟨Type⟩ ⟨Identifier⟩)*
P10· · + • • ⟨Actuals⟩ → ⟨Expr⟩ (, ⟨Expr⟩)*
P11 + • • • • ⟨VarDecl⟩ → ⟨Type⟩ ⟨Identifier⟩ (, ⟨Identifier⟩)* ;
2

<!-- PDF page 13 -->

P12 + • • • • ⟨Block⟩ → { (⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P13· · + • • ⟨Stmt⟩ → return ⟨Expr⟩ ;
P14· + • • • ⟨Stmt⟩ → if ( ⟨Expr⟩ ) ⟨Block⟩ else ⟨Block⟩
P15· + • • • ⟨Stmt⟩ → while ( ⟨Expr⟩ ) ⟨Block⟩
P16· + • • • ⟨Stmt⟩ → break ;
P17 + • • • • ⟨Stmt⟩ → ⟨Var⟩= ⟨Expr⟩ ;
P18 + • • • • ⟨Stmt⟩ → ;
P19· · · + • ⟨Stmt⟩ → ⟨ObjName⟩. ⟨MethodName⟩ ( (⟨Actuals⟩)? )
;
P20· · · + • ⟨Expr⟩ → this P21· · · + • ⟨Expr⟩ → null P22· · · + • ⟨Expr⟩ → new ⟨ClassName⟩ ( (⟨Actuals⟩)? ) P23· · · + • ⟨Expr⟩ → ⟨ObjName⟩. ⟨MethodName⟩ ( (⟨Actuals⟩)? ) P24· · + – · ⟨Expr⟩ → ⟨MethodName⟩ ( (⟨Actuals⟩)? )
P25 + • • • • ⟨Expr⟩ → ( ⟨Expr⟩ ? ⟨Expr⟩ : ⟨Expr⟩ )
P26 + • • • • ⟨Expr⟩ → ( ⟨Expr⟩ ⟨Binop⟩ ⟨Expr⟩ )
P27 + • • • • ⟨Expr⟩ → ( ⟨Unop⟩ ⟨Expr⟩ )
P28 + • • • • ⟨Expr⟩ → ( ⟨Expr⟩ )
P29· · · · + ⟨Expr⟩ → ( ( ⟨Type⟩ ) ⟨Expr⟩ ) P30· · · · + ⟨Expr⟩ → ( ⟨Expr⟩ instanceof ⟨ClassName⟩ ) P31 + • • • • ⟨Expr⟩ → ⟨Var⟩
P32 + • • • • ⟨Expr⟩ → ⟨Literal⟩
P33 + • • • • ⟨Binop⟩ → [+-*/%&|<>=]
P34 + • • • • ⟨Unop⟩ → [~!]
P35· · · + • ⟨Type⟩ → void
P36· · · + • ⟨Type⟩ → ⟨ClassName⟩ P37 + • • • • ⟨Type⟩ → int
P38 + • • • • ⟨Type⟩ → bool
P39 + • • • • ⟨Type⟩ → String
P40 + • • • • ⟨Literal⟩ → ⟨Num⟩
P41 + • • • • ⟨Literal⟩ → true
P42 + • • • • ⟨Literal⟩ → false
P43 + • • • • ⟨Literal⟩ → ⟨String⟩
P44· · · + • ⟨ClassName⟩ → ⟨Identifier⟩
P45· · + • • ⟨MethodName⟩ → ⟨Identifier⟩
P46· · · + • ⟨ObjName⟩ → ⟨Var⟩
P47· · · + • ⟨ObjName⟩ → this
P48· · · · + ⟨ObjName⟩ → super
P49· · · + • ⟨ObjName⟩ → ( ⟨Expr⟩ )
P50 + • • • • ⟨Var⟩ → ⟨Identifier⟩
P51 + • • • • ⟨Num⟩ → 0|[1-9]([0-9])* P52 + • • • • ⟨String⟩ → " (string char)*"
P53 + • • • • ⟨Identifier⟩ → [a-zA-Z]([a-zA-Z0-9_])*
3
Method-call
statement.
Reference to
current object.
A null object.
Create a new
object.
Invoke an in-
stance method.
Runtime cast
to class type.
Returns a
Boolean value.
User-defined
type.
No leading ze-
ros.
