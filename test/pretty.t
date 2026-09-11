Pretty-printing re-emits valid LO0 source with canonical parentheses.

  $ liveoakc print examples/lo0/decls.lo
  class Main () {
      int main() {
          int a, b, c;
          bool flag;
          String name;
          a = 0;
          flag = true;
          name = "liveoak";
          return 0;
      }
  }

  $ liveoakc print examples/lo0/grouping.lo
  class Main () {
      int main() {
          int x;
          x = x;
          x = (x + x);
          return 0;
      }
  }

  $ liveoakc print examples/lo0/strings.lo
  class Main () {
      int main() {
          String s;
          s = "";
          s = "plain";
          s = "tab\there";
          s = "newline\nhere";
          s = "return\rhere";
          s = "quote\"here";
          s = "backslash\\here";
          s = "H is H, smiley is 😀";
          s = "raw unicode: héllo wörld ✓";
          return 0;
      }
  }

LO-1 control flow prints with braces on the statement's indent level.

  $ liveoakc print examples/lo1/control_flow.lo
  class Main () {
      int main() {
          int i, n;
          bool done;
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
          return 0;
      }
  }

Printing is idempotent: print . parse . print = print.

  $ liveoakc print examples/lo0/kitchen_sink.lo > once
  $ liveoakc print - < once > twice
  $ diff once twice

  $ liveoakc print examples/lo1/control_flow.lo > once
  $ liveoakc print - < once > twice
  $ diff once twice

LO-2 methods print with a blank line between declarations; formals and
actuals are comma-separated.

  $ liveoakc print examples/lo2/test_30.lo
  class Main () {
      int main() {
          return this.fact(5);
      }
      int fact(int a) {
          int b;
          if ((a = 0)) {
              b = 1;
          } else {
              b = (a * this.fact((a - 1)));
          }
          return b;
      }
  }

  $ liveoakc print examples/lo2/test_30.lo > once
  $ liveoakc print - < once > twice
  $ diff once twice

LO-3 classes print one section opener per line, members indented beneath
it; a class without fields keeps its empty parentheses on the header line.

  $ liveoakc print examples/lo3/classes.lo
  class Greeter (
      String prefix;
  ) [
      Greeter() {
          this("Hello, ");
      }
      Greeter(String value) {
          prefix = value;
      }
  ] {
      String hello(String name) {
          return (prefix + name);
      }
      void print(String name) {
          out.print_string(this.hello(name));
      }
  }
  
  class Main (
      Greeter greeter;
  ) [
      Main() {
          greeter = null;
      }
  ] {
      int main() {
          Greeter local;
          local = new Greeter();
          greeter = null;
          local.print("LiveOak");
          (new Greeter("Hi, ")).print("LO-3");
          return 0;
      }
  }
  $ liveoakc print examples/lo3/classes.lo > once
  $ liveoakc print - < once > twice
  $ diff once twice

  $ printf 'class Empty () {}\n' | liveoakc print -
  class Empty () {
  }
