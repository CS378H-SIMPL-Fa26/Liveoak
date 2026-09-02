# Per-level grammars

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 85–92.

<!-- PDF page 85 -->

Appendix A
Per-Level Grammars
The Grammar chapter shows every production with its per-level status; the tables here give the
exact grammar at each individual level.
Each table uses the same row markup as the Grammar chapter’s source: a production Id set
in bold green is added at that level, one in bold brown is modified at that level relative to the
level below, one in bold orange marks a deleted (retired) form, and an Id in plain black is carried
unchanged. Only the productions present at the level are shown; the stable P-numbers therefore
skip the absent slots.
75

<!-- PDF page 86 -->

76 APPENDIX A. PER-LEVEL GRAMMARS
A.1 LiveOak-0: Expressions, Assignment Statements, Sequential
Control Flow
Id Production Comments
P3 ⟨Program⟩ → ⟨Body⟩ Start here.
P8 ⟨Body⟩ → (⟨VarDecl⟩)* ⟨Block⟩
P11 ⟨VarDecl⟩ → ⟨Type⟩ ⟨Identifier⟩ (, ⟨Identifier⟩)*
;
P12 ⟨Block⟩ → { (⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P17 ⟨Stmt⟩ → ⟨Var⟩= ⟨Expr⟩ ;
P18 ⟨Stmt⟩ → ;
P25 ⟨Expr⟩ → ( ⟨Expr⟩ ? ⟨Expr⟩ : ⟨Expr⟩ )
P26 ⟨Expr⟩ → ( ⟨Expr⟩ ⟨Binop⟩ ⟨Expr⟩ )
P27 ⟨Expr⟩ → ( ⟨Unop⟩ ⟨Expr⟩ )
P28 ⟨Expr⟩ → ( ⟨Expr⟩ )
P31 ⟨Expr⟩ → ⟨Var⟩
P32 ⟨Expr⟩ → ⟨Literal⟩
P33 ⟨Binop⟩ → [+-*/%&|<>=]
P34 ⟨Unop⟩ → [~!]
P37 ⟨Type⟩ → int
P38 ⟨Type⟩ → bool
P39 ⟨Type⟩ → String
P40 ⟨Literal⟩ → ⟨Num⟩
P41 ⟨Literal⟩ → true
P42 ⟨Literal⟩ → false
P43 ⟨Literal⟩ → ⟨String⟩
P50 ⟨Var⟩ → ⟨Identifier⟩
P51 ⟨Num⟩ → 0|[1-9]([0-9])* No leading zeros.
P52 ⟨String⟩ → " (string char)*"
P53 ⟨Identifier⟩ → [a-zA-Z]([a-zA-Z0-9_])*

<!-- PDF page 87 -->

A.2. LIVEOAK-1 77
A.2 LiveOak-1: Imperative Programming with Structured Con-
trol Flow
Id Production Comments
P3 ⟨Program⟩ → ⟨Body⟩
P8 ⟨Body⟩ → (⟨VarDecl⟩)* ⟨Block⟩
P11 ⟨VarDecl⟩ → ⟨Type⟩ ⟨Identifier⟩ (, ⟨Identifier⟩)*
;
P12 ⟨Block⟩ → { (⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P14 ⟨Stmt⟩ → if ( ⟨Expr⟩ ) ⟨Block⟩ else ⟨Block⟩
P15 ⟨Stmt⟩ → while ( ⟨Expr⟩ ) ⟨Block⟩
P16 ⟨Stmt⟩ → break ;
P17 ⟨Stmt⟩ → ⟨Var⟩= ⟨Expr⟩ ;
P18 ⟨Stmt⟩ → ;
P25 ⟨Expr⟩ → ( ⟨Expr⟩ ? ⟨Expr⟩ : ⟨Expr⟩ )
P26 ⟨Expr⟩ → ( ⟨Expr⟩ ⟨Binop⟩ ⟨Expr⟩ )
P27 ⟨Expr⟩ → ( ⟨Unop⟩ ⟨Expr⟩ )
P28 ⟨Expr⟩ → ( ⟨Expr⟩ )
P31 ⟨Expr⟩ → ⟨Var⟩
P32 ⟨Expr⟩ → ⟨Literal⟩
P33 ⟨Binop⟩ → [+-*/%&|<>=]
P34 ⟨Unop⟩ → [~!]
P37 ⟨Type⟩ → int
P38 ⟨Type⟩ → bool
P39 ⟨Type⟩ → String
P40 ⟨Literal⟩ → ⟨Num⟩
P41 ⟨Literal⟩ → true
P42 ⟨Literal⟩ → false
P43 ⟨Literal⟩ → ⟨String⟩
P50 ⟨Var⟩ → ⟨Identifier⟩
P51 ⟨Num⟩ → 0|[1-9]([0-9])* No leading zeros.
P52 ⟨String⟩ → " (string char)*"
P53 ⟨Identifier⟩ → [a-zA-Z]([a-zA-Z0-9_])*

<!-- PDF page 88 -->

78 APPENDIX A. PER-LEVEL GRAMMARS
A.3 LiveOak-2: Procedural Programming
Id Production Comments
P2 ⟨Program⟩ → (⟨MethodDecl⟩)* Start here.
P7 ⟨MethodDecl⟩ → ⟨Type⟩ ⟨MethodName⟩ (
(⟨Formals⟩)? ) {
(⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P9 ⟨Formals⟩ → ⟨Type⟩ ⟨Identifier⟩
(, ⟨Type⟩ ⟨Identifier⟩)*
P10 ⟨Actuals⟩ → ⟨Expr⟩ (, ⟨Expr⟩)*
P11 ⟨VarDecl⟩ → ⟨Type⟩ ⟨Identifier⟩ (, ⟨Identifier⟩)*
;
P12 ⟨Block⟩ → { (⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P13 ⟨Stmt⟩ → return ⟨Expr⟩ ;
P14 ⟨Stmt⟩ → if ( ⟨Expr⟩ ) ⟨Block⟩ else ⟨Block⟩
P15 ⟨Stmt⟩ → while ( ⟨Expr⟩ ) ⟨Block⟩
P16 ⟨Stmt⟩ → break ;
P17 ⟨Stmt⟩ → ⟨Var⟩= ⟨Expr⟩ ;
P18 ⟨Stmt⟩ → ;
P24 ⟨Expr⟩ → ⟨MethodName⟩ ( (⟨Actuals⟩)? ) Invoke a method.
P25 ⟨Expr⟩ → ( ⟨Expr⟩ ? ⟨Expr⟩ : ⟨Expr⟩ )
P26 ⟨Expr⟩ → ( ⟨Expr⟩ ⟨Binop⟩ ⟨Expr⟩ )
P27 ⟨Expr⟩ → ( ⟨Unop⟩ ⟨Expr⟩ )
P28 ⟨Expr⟩ → ( ⟨Expr⟩ )
P31 ⟨Expr⟩ → ⟨Var⟩
P32 ⟨Expr⟩ → ⟨Literal⟩
P33 ⟨Binop⟩ → [+-*/%&|<>=]
P34 ⟨Unop⟩ → [~!]
P37 ⟨Type⟩ → int
P38 ⟨Type⟩ → bool
P39 ⟨Type⟩ → String
P40 ⟨Literal⟩ → ⟨Num⟩
P41 ⟨Literal⟩ → true
P42 ⟨Literal⟩ → false
P43 ⟨Literal⟩ → ⟨String⟩
P45 ⟨MethodName⟩ → ⟨Identifier⟩
P50 ⟨Var⟩ → ⟨Identifier⟩
P51 ⟨Num⟩ → 0|[1-9]([0-9])* No leading zeros.
P52 ⟨String⟩ → " (string char)*"
P53 ⟨Identifier⟩ → [a-zA-Z]([a-zA-Z0-9_])*

<!-- PDF page 89 -->

A.4. LIVEOAK-3 79
A.4 LiveOak-3: Objects and Classes, No Inheritance
Id Production Comments
P1 ⟨Program⟩ → (⟨ClassDecl⟩)*
P4 ⟨ClassDecl⟩ → class ⟨ClassName⟩ (
Class declaration.
(⟨VarDecl⟩)* )
( [ (⟨ConstructorDecl⟩)+ ] )?
{ (⟨MethodDecl⟩)* }
P5 ⟨ConstructorDecl⟩ → ⟨ClassName⟩ (
Constructor declaration.
(⟨Formals⟩)? ) {
( this ( (⟨Actuals⟩)? ) ; )?
(⟨VarDecl⟩)* (⟨Stmt⟩)* }
P7 ⟨MethodDecl⟩ → ⟨Type⟩ ⟨MethodName⟩ (
(⟨Formals⟩)? ) {
(⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P9 ⟨Formals⟩ → ⟨Type⟩ ⟨Identifier⟩
(, ⟨Type⟩ ⟨Identifier⟩)*
P10 ⟨Actuals⟩ → ⟨Expr⟩ (, ⟨Expr⟩)*
P11 ⟨VarDecl⟩ → ⟨Type⟩ ⟨Identifier⟩ (, ⟨Identifier⟩)*
;
P12 ⟨Block⟩ → { (⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P13 ⟨Stmt⟩ → return ⟨Expr⟩ ;
P14 ⟨Stmt⟩ → if ( ⟨Expr⟩ ) ⟨Block⟩ else ⟨Block⟩
P15 ⟨Stmt⟩ → while ( ⟨Expr⟩ ) ⟨Block⟩
P16 ⟨Stmt⟩ → break ;
P17 ⟨Stmt⟩ → ⟨Var⟩= ⟨Expr⟩ ;
P18 ⟨Stmt⟩ → ;
P19 ⟨Stmt⟩ → ⟨ObjName⟩. ⟨MethodName⟩ (
Method-call statement.
(⟨Actuals⟩)? ) ;
P20 ⟨Expr⟩ → this Reference to current object.
P21 ⟨Expr⟩ → null A null object.
P22 ⟨Expr⟩ → new ⟨ClassName⟩ ( (⟨Actuals⟩)? ) Create a new object.
P23 ⟨Expr⟩ → ⟨ObjName⟩. ⟨MethodName⟩ (
Invoke an instance method.
(⟨Actuals⟩)? )
P25 ⟨Expr⟩ → ( ⟨Expr⟩ ? ⟨Expr⟩ : ⟨Expr⟩ )
P26 ⟨Expr⟩ → ( ⟨Expr⟩ ⟨Binop⟩ ⟨Expr⟩ )
P27 ⟨Expr⟩ → ( ⟨Unop⟩ ⟨Expr⟩ )
P28 ⟨Expr⟩ → ( ⟨Expr⟩ )
P31 ⟨Expr⟩ → ⟨Var⟩
P32 ⟨Expr⟩ → ⟨Literal⟩
P33 ⟨Binop⟩ → [+-*/%&|<>=]
P34 ⟨Unop⟩ → [~!]
P35 ⟨Type⟩ → void
P36 ⟨Type⟩ → ⟨ClassName⟩ User-defined type.
P37 ⟨Type⟩ → int
P38 ⟨Type⟩ → bool
P39 ⟨Type⟩ → String
P40 ⟨Literal⟩ → ⟨Num⟩

<!-- PDF page 90 -->

80 APPENDIX A. PER-LEVEL GRAMMARS
P41 ⟨Literal⟩ → true
P42 ⟨Literal⟩ → false
P43 ⟨Literal⟩ → ⟨String⟩
P44 ⟨ClassName⟩ → ⟨Identifier⟩
P45 ⟨MethodName⟩ → ⟨Identifier⟩
P46 ⟨ObjName⟩ → ⟨Var⟩
P47 ⟨ObjName⟩ → this
P49 ⟨ObjName⟩ → ( ⟨Expr⟩ )
P50 ⟨Var⟩ → ⟨Identifier⟩
P51 ⟨Num⟩ → 0|[1-9]([0-9])* No leading zeros.
P52 ⟨String⟩ → " (string char)*"
P53 ⟨Identifier⟩ → [a-zA-Z]([a-zA-Z0-9_])*

<!-- PDF page 91 -->

A.5. LIVEOAK-4 81
A.5 LiveOak-4: Objects and Classes, Single Inheritance
Id Production Comments
P1 ⟨Program⟩ → (⟨ClassDecl⟩)*
P4 ⟨ClassDecl⟩ → class ⟨ClassName⟩
Class/subclass declaration.
( extends ⟨ClassName⟩)? ( (⟨VarDecl⟩)* )
( [ (⟨ConstructorDecl⟩)+ ] )?
{ (⟨MethodDecl⟩)* }
P5 ⟨ConstructorDecl⟩ → ⟨ClassName⟩ (
Constructor declaration.
(⟨Formals⟩)? ) {
( this ( (⟨Actuals⟩)? ) ; )?
(⟨VarDecl⟩)* (⟨Stmt⟩)* }
P6 ⟨ConstructorDecl⟩ → ⟨ClassName⟩ (
Constructor declaration
(⟨Formals⟩)? ) {
( super ( (⟨Actuals⟩)? ) ; )?
calling superclass
constructor.
(⟨VarDecl⟩)* (⟨Stmt⟩)* }
P7 ⟨MethodDecl⟩ → ⟨Type⟩ ⟨MethodName⟩ (
(⟨Formals⟩)? ) {
(⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P9 ⟨Formals⟩ → ⟨Type⟩ ⟨Identifier⟩
(, ⟨Type⟩ ⟨Identifier⟩)*
P10 ⟨Actuals⟩ → ⟨Expr⟩ (, ⟨Expr⟩)*
P11 ⟨VarDecl⟩ → ⟨Type⟩ ⟨Identifier⟩ (, ⟨Identifier⟩)*
;
P12 ⟨Block⟩ → { (⟨VarDecl⟩)* (⟨Stmt⟩)+ }
P13 ⟨Stmt⟩ → return ⟨Expr⟩ ;
P14 ⟨Stmt⟩ → if ( ⟨Expr⟩ ) ⟨Block⟩ else ⟨Block⟩
P15 ⟨Stmt⟩ → while ( ⟨Expr⟩ ) ⟨Block⟩
P16 ⟨Stmt⟩ → break ;
P17 ⟨Stmt⟩ → ⟨Var⟩= ⟨Expr⟩ ;
P18 ⟨Stmt⟩ → ;
P19 ⟨Stmt⟩ → ⟨ObjName⟩. ⟨MethodName⟩ (
Method-call statement.
(⟨Actuals⟩)? ) ;
P20 ⟨Expr⟩ → this Reference to current object.
P21 ⟨Expr⟩ → null A null object.
P22 ⟨Expr⟩ → new ⟨ClassName⟩ ( (⟨Actuals⟩)? ) Create a new object.
P23 ⟨Expr⟩ → ⟨ObjName⟩. ⟨MethodName⟩ (
Invoke an instance method.
(⟨Actuals⟩)? )
P25 ⟨Expr⟩ → ( ⟨Expr⟩ ? ⟨Expr⟩ : ⟨Expr⟩ )
P26 ⟨Expr⟩ → ( ⟨Expr⟩ ⟨Binop⟩ ⟨Expr⟩ )
P27 ⟨Expr⟩ → ( ⟨Unop⟩ ⟨Expr⟩ )
P28 ⟨Expr⟩ → ( ⟨Expr⟩ )
P29 ⟨Expr⟩ → ( ( ⟨Type⟩ ) ⟨Expr⟩ ) Runtime cast to class type.
P30 ⟨Expr⟩ → ( ⟨Expr⟩ instanceof ⟨ClassName⟩ ) Returns a Boolean value.
P31 ⟨Expr⟩ → ⟨Var⟩
P32 ⟨Expr⟩ → ⟨Literal⟩
P33 ⟨Binop⟩ → [+-*/%&|<>=]

<!-- PDF page 92 -->

82 APPENDIX A. PER-LEVEL GRAMMARS
P34 ⟨Unop⟩ → [~!]
P35 ⟨Type⟩ → void
P36 ⟨Type⟩ → ⟨ClassName⟩ User-defined type.
P37 ⟨Type⟩ → int
P38 ⟨Type⟩ → bool
P39 ⟨Type⟩ → String
P40 ⟨Literal⟩ → ⟨Num⟩
P41 ⟨Literal⟩ → true
P42 ⟨Literal⟩ → false
P43 ⟨Literal⟩ → ⟨String⟩
P44 ⟨ClassName⟩ → ⟨Identifier⟩
P45 ⟨MethodName⟩ → ⟨Identifier⟩
P46 ⟨ObjName⟩ → ⟨Var⟩
P47 ⟨ObjName⟩ → this
P48 ⟨ObjName⟩ → super
P49 ⟨ObjName⟩ → ( ⟨Expr⟩ )
P50 ⟨Var⟩ → ⟨Identifier⟩
P51 ⟨Num⟩ → 0|[1-9]([0-9])* No leading zeros.
P52 ⟨String⟩ → " (string char)*"
P53 ⟨Identifier⟩ → [a-zA-Z]([a-zA-Z0-9_])*
