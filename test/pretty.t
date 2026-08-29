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

LO-1 control flow prints with braces on the statement's indent level.

  $ liveoakc print examples/lo1/control_flow.lo
  int i, n;
  bool done;
  {
      int total;
      i = 0;
      n = 10;
      total = 0;
      done = false;
      while ((i < n)) {
          int step;
          step = 1;
          total = (total + i);
          if ((total > 100)) {
              done = true;
              break;
          } else {
              ;
          }
          i = (i + step);
      }
      if (done) {
          total = 0;
      } else {
          total = (total + 1);
      }
  }

Printing is idempotent: print . parse . print = print.

  $ liveoakc print examples/lo0/kitchen_sink.lo > once
  $ liveoakc print - < once > twice
  $ diff once twice

  $ liveoakc print examples/lo1/control_flow.lo > once
  $ liveoakc print - < once > twice
  $ diff once twice
