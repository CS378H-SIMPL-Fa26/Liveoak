Lowering to LOIR is a pass of the native pipeline only, after layout. Its dump
goes to stderr like every other pass's, leaving the assembly on stdout.

  $ liveoakc native-asm -dump-after lower examples/lo0/minimal.lo 2>&1 >/dev/null | sed -n '/^func lo.user.Main.main/,/^}/p'
  func lo.user.Main.main(ptr this) -> int {
  lo.user.Main.main:     ; entry
    ret 0
  }

-stop-after lower ends the pipeline before any assembly is produced:

  $ liveoakc native-asm -stop-after lower examples/lo0/minimal.lo
