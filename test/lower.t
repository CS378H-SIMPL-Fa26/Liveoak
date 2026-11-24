Lowering to LOIR is a pass of the native pipeline only, after layout. Its dump
goes to stderr like every other pass's, leaving the assembly on stdout.

  $ liveoakc native-asm -dump-after lower examples/lo0/minimal.lo 2>&1 >/dev/null | sed -n '/^func lo.user.Main.main/,/^}/p'
  func lo.user.Main.main(ptr this) -> int {
    source main@2 -> int (this: Main@2)
  lo.user.Main.main:     ; entry
    ret 0
  }

-stop-after lower ends the pipeline before any assembly is produced:

  $ liveoakc native-asm -stop-after lower examples/lo0/minimal.lo

LOIR keeps what the source declared for debug information to read back: each
field's declared type, and for every source function its name, line, return
type and named variables. A function the compiler makes up has none.

  $ cat > shapes.lo <<'LO'
  > class Shape(int id; String name;) [
  >   Shape(int i) { id = i; }
  > ] {
  >   bool same(Shape other) { Square s; return (other = this); }
  > }
  > 
  > class Square extends Shape (int side;) [
  >   Square(int i, int s) { super(i); side = s; }
  > ] { }
  > 
  > class Main() {
  >   int main() { Shape s; s = new Square(1, 3); return 0; }
  > }
  > LO
  $ liveoakc loir shapes.lo | grep -E '^func|fields|source'
    fields int Shape.id: int, ptr Shape.name: String
    fields int Shape.id: int, ptr Shape.name: String, int Square.side: int
  func lo.user.Shape.same(ptr this, ptr other) -> bool {
    source same@4 -> bool (this: Shape@4, other: Shape@4, s: Square@4)
  func lo.ctor.Shape.1(ptr this, int i) -> void {
    source Shape@2 -> void (this: Shape@2, i: int@2)
  func lo.ctor.Square.2(ptr this, int i, int s) -> void {
    source Square@8 -> void (this: Square@8, i: int@8, s: int@8)
  func lo.user.Main.main(ptr this) -> int {
    source main@12 -> int (this: Main@12, s: Shape@12)
  func lo.ctor.Main.0(ptr this) -> void {
    source Main@11 -> void (this: Main@11)
  func lo.start() -> int {
