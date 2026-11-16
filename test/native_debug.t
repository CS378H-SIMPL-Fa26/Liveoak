A debug build (-g) names the source in the line table and maps each function's
code to the line that declares it. A function the compiler makes up, such as
the entry or the prelude's adapters, gets no line of its own.

  $ cat > counter.lo <<'LO'
  > class Counter(int n;) [
  >   Counter(int start) {
  >     n = start;
  >   }
  > ] {
  >   int next() {
  >     n = (n + 1);
  >     return n;
  >   }
  > }
  > 
  > class Main() {
  >   int main() {
  >     Counter c;
  >     c = new Counter(41);
  >     return c.next();
  >   }
  > }
  > LO
  $ liveoakc native-asm -g counter.lo | grep -E '^(\.file|\.loc|lo\.(user|ctor|start)[^ ]*:)' | sed "s|$PWD|\$PWD|"
  .file 0 "$PWD" "counter.lo"
  .file 1 "counter.lo"
  lo.user.Input.read_int:
  lo.user.Input.read_bool:
  lo.user.Input.read_string:
  lo.user.Input.eof:
  lo.user.Output.print_int:
  lo.user.Output.print_bool:
  lo.user.Output.print_string:
  lo.user.Output.println:
  lo.user.Counter.next:
  .loc 1 6
  lo.ctor.Counter.1:
  .loc 1 2
  lo.user.Main.main:
  .loc 1 13
  lo.ctor.Main.0:
  .loc 1 12
  lo.start:

Without -g the assembly carries no line information.

  $ liveoakc native-asm counter.lo | grep -cE '^\.(file|loc)'
  0
  [1]
