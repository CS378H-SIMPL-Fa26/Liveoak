Pretty-printing re-emits valid LO0 source with canonical parentheses.

  $ liveoakc print examples/lo0/decls.lo
  int a, b, c;
  bool flag;
  String name;
  {
      a = 0;
      flag = true;
      name = "liveoak";
  }

  $ liveoakc print examples/lo0/grouping.lo
  int x;
  {
      x = x;
      x = (x + x);
  }

  $ liveoakc print examples/lo0/strings.lo
  String s;
  {
      s = "";
      s = "plain";
      s = "tab\there";
      s = "newline\nhere";
      s = "return\rhere";
      s = "quote\"here";
      s = "backslash\\here";
      s = "H is H, smiley is 😀";
      s = "raw unicode: héllo wörld ✓";
  }

Printing is idempotent: print . parse . print = print.

  $ liveoakc print examples/lo0/kitchen_sink.lo > once
  $ liveoakc print - < once > twice
  $ diff once twice
