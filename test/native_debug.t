A debug build (-g) records a function's declaration line and marks the entry
with initialized parameter and local homes, plus executable statement lines.
Compiler-generated entry and prelude adapters get no statement lines.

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
  lo.user.Input.read_int:
  lo.user.Input.read_bool:
  lo.user.Input.read_string:
  lo.user.Input.eof:
  lo.user.Output.print_int:
  lo.user.Output.print_bool:
  lo.user.Output.print_string:
  lo.user.Output.println:
  lo.user.Counter.next:
  .loc 0 6 0 is_stmt 0
  .loc 0 6 0 is_stmt 1 prologue_end
  .loc 0 7 0 is_stmt 1
  .loc 0 8 0 is_stmt 1
  lo.ctor.Counter.1:
  .loc 0 2 0 is_stmt 0
  .loc 0 2 0 is_stmt 1 prologue_end
  .loc 0 3 0 is_stmt 1
  lo.user.Main.main:
  .loc 0 13 0 is_stmt 0
  .loc 0 13 0 is_stmt 1 prologue_end
  .loc 0 15 0 is_stmt 1
  .loc 0 16 0 is_stmt 1
  lo.ctor.Main.0:
  .loc 0 12 0 is_stmt 0
  .loc 0 12 0 is_stmt 1 prologue_end
  lo.start:

Without -g the assembly carries no line information.

  $ liveoakc native-asm counter.lo | grep -cE '^\.(file|loc)'
  0
  [1]


Typed debug metadata and call frame rules are emitted only for debug builds.

  $ liveoakc native-asm -g counter.lo | grep -E '^\.pushsection \.debug_(abbrev|info)' | sort
  .pushsection .debug_abbrev,"",@progbits
  .pushsection .debug_info,"",@progbits
  $ liveoakc native-asm -g counter.lo | grep -q '^  \.byte 0x91$'
  $ liveoakc native-asm -g counter.lo | grep -c '^\.cfi_startproc'
  6
  $ liveoakc native-asm counter.lo | grep -cE '^\.cfi_startproc|^\.pushsection \.debug_'
  0
  [1]
