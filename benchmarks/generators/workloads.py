"""Reference workloads and the LiveOak fixture generator."""
from pathlib import Path

ITEMS = 60_000
BATCHES = 24
CASES = ("single", "dispatch", "live_state", "nested")
LIFETIMES = {"short": (12_000, 120), "long": (3, 480_000)}
LIFETIME_CASES = tuple(f"{case}_{lifetime}" for case in CASES for lifetime in LIFETIMES)
SITE_COUNTS = (1, 2, 4, 8)
SWEEP_CASES = tuple(f"sites_{count}" for count in SITE_COUNTS)
SEQUENTIAL_CASES = tuple(f"sequential_{count}" for count in SITE_COUNTS)


def single(n):
    for i in range(n):
        yield i % 97


def dispatch(n):
    for i in range(0, n, 8):
        yield i % 97
        yield (i + 1) % 97
        yield (i + 2) % 97
        yield (i + 3) % 97
        yield (i + 4) % 97
        yield (i + 5) % 97
        yield (i + 6) % 97
        yield (i + 7) % 97


def live_state(n, seed):
    a, b, c, d, e, f, g, h = (seed + i for i in range(8))
    for _ in range(n):
        yield (a + b + c + d + e + f + g + h) % 97
        a += 1
        b += 2


def nested(n):
    for outer in range(n // 24):
        for inner in range(96):
            if (outer + inner) % 2 == 0:
                if inner % 4 < 2:
                    yield (outer * 13 + inner) % 97


def consume(case):
    total = 0
    for batch in range(BATCHES):
        if case == "single":
            stream = single(ITEMS)
        elif case == "dispatch":
            stream = dispatch(ITEMS)
        elif case == "nested":
            stream = nested(ITEMS)
        else:
            assert case == "live_state"
            stream = live_state(ITEMS, batch)
        for value in stream:
            total += value
    return total


MAIN = """class Main () {{
    int main() {{
        int batch, total, value;
        gen int stream;
        while ((batch < {batches})) {{
            stream = this.values({args});
            value = stream.next();
            while ((! stream.done())) {{
                total = (total + value);
                value = stream.next();
            }}
            batch = (batch + 1);
        }}
        return total;
    }}

    gen int values({params}) {{
        {body}
    }}
}}
"""


NESTED_CHECK = """class Main () {{
    int check(int n) {{
        int count, expected, value;
        gen int stream;
        stream = this.values(n);
        value = stream.next();
        while ((! stream.done())) {{
            if ((! (count < n))) {{ return 1; }} else {{ count = count; }}
            expected = {expected};
            if ((! (value = expected))) {{ return 2; }} else {{ count = count; }}
            count = (count + 1);
            value = stream.next();
        }}
        if ((! (count = n))) {{ return 3; }} else {{ count = count; }}
        return 0;
    }}

    int main() {{
        int status;
        if ((! (this.check(0) = 0))) {{ return 10; }} else {{ status = status; }}
        if ((! (this.check(24) = 0))) {{ return 20; }} else {{ status = status; }}
        if ((! (this.check(48) = 0))) {{ return 30; }} else {{ status = status; }}
        if ((! (this.check({args}) = 0))) {{ return 40; }} else {{ status = status; }}
        return 0;
    }}

    gen int values({params}) {{
        {body}
    }}
}}
"""


def yield_tree(lo, hi):
    if hi - lo == 1:
        return ["yield value;"]
    mid = (lo + hi) // 2
    return [
        f"if ((route < {mid})) {{",
        *["    " + line for line in yield_tree(lo, mid)],
        "} else {",
        *["    " + line for line in yield_tree(mid, hi)],
        "}",
    ]


def render_sweep(sites):
    assert ITEMS % 24 == 0 and 24 % sites == 0
    body = [
        "int outer, inner, value, route;",
        "while ((outer < (n / 24))) {",
        "    inner = 0;",
        "    while ((inner < 24)) {",
        "        value = (((outer * 13) + inner) % 97);",
        f"        route = (inner % {sites});",
        *["        " + line for line in yield_tree(0, sites)],
        "        inner = (inner + 1);",
        "    }",
        "    outer = (outer + 1);",
        "}",
    ]
    return MAIN.format(batches=BATCHES, args=ITEMS, params="int n",
                       body="\n        ".join(body))


def render_sequential(sites):
    assert ITEMS % 24 == 0 and 24 % sites == 0
    body = [
        "int outer, inner, group;",
        "while ((outer < (n / 24))) {",
        "    inner = 0;",
        "    while ((inner < 24)) {",
        "        group = ((outer * 13) + inner);",
        "        yield (group % 97);",
        *[f"        yield ((group + {offset}) % 97);" for offset in range(1, sites)],
        f"        inner = (inner + {sites});",
        "    }",
        "    outer = (outer + 1);",
        "}",
    ]
    return MAIN.format(batches=BATCHES, args=ITEMS, params="int n",
                       body="\n        ".join(body))


def render_two_branch_check():
    expected = ("(((((count / 24) * 100) + ((count % 24) * 2))\n"
                "                         + ((count / 2) * 3)) + (count % 2))")
    body = """int outer, inner, marker;
        while ((outer < (n / 24))) {
            inner = 0;
            while ((inner < 48)) {
                if (((inner % 2) = 0)) {
                    if ((((inner / 2) % 2) = 0)) {
                        yield (((outer * 100) + inner) + marker);
                        marker = (marker + 1);
                    } else {
                        yield (((outer * 100) + inner) + marker);
                        marker = (marker + 2);
                    }
                } else { inner = inner; }
                inner = (inner + 1);
            }
            outer = (outer + 1);
        }"""
    return NESTED_CHECK.format(args=ITEMS, params="int n", body=body, expected=expected)


def lifetime_checksums():
    generators = {"single": single, "dispatch": dispatch, "live_state": live_state, "nested": nested}
    checksums = {}
    for lifetime, (batches, items) in LIFETIMES.items():
        assert batches * items == BATCHES * ITEMS
        for case, generate in generators.items():
            if case == "live_state":
                total = sum(sum(generate(items, batch)) for batch in range(batches))
            else:
                total = batches * sum(generate(items))
            checksums[f"{case}_{lifetime}"] = total
    return checksums


def render_liveoak(case, template=MAIN, *, batches=BATCHES, items=ITEMS):
    args = str(items)
    params = "int n"
    if case == "single":
        body = [
            "int i;",
            "while ((i < n)) {",
            "    yield (i % 97);",
            "    i = (i + 1);",
            "}",
        ]
    elif case == "dispatch":
        assert items % 8 == 0
        body = ["int i;", "while ((i < n)) {"]
        body += ["    yield (i % 97);"]
        body += [f"    yield ((i + {offset}) % 97);" for offset in range(1, 8)]
        body += ["    i = (i + 8);", "}"]
    elif case == "nested":
        assert items % 24 == 0
        body = [
            "int outer, inner;",
            "while ((outer < (n / 24))) {",
            "    inner = 0;",
            "    while ((inner < 96)) {",
            "        if ((((outer + inner) % 2) = 0)) {",
            "            if (((inner % 4) < 2)) {",
            "                yield (((outer * 13) + inner) % 97);",
            "            } else { inner = inner; }",
            "        } else { inner = inner; }",
            "        inner = (inner + 1);",
            "    }",
            "    outer = (outer + 1);",
            "}",
        ]
    else:
        assert case == "live_state"
        args += ", batch"
        params += ", int seed"
        body = ["int i, a, b, c, d, e, f, g, h;", "a = seed;"]
        body += [f"{var} = (seed + {offset});" for offset, var in enumerate("bcdefgh", 1)]
        body += [
            "while ((i < n)) {",
            "    yield ((((((((a + b) + c) + d) + e) + f) + g) + h) % 97);",
            "    a = (a + 1);",
            "    b = (b + 2);",
            "    i = (i + 1);",
            "}",
        ]
    return template.format(
        batches=batches, args=args, params=params, body="\n        ".join(body),
        expected=("(((((count / 24) * 13) + ((count % 24) * 4))\n"
                  "                         + ((count / 24) % 2)) % 97)"),
    )


if __name__ == "__main__":
    directory = Path(__file__).with_name("liveoak")
    for workload in CASES:
        (directory / f"{workload}.lo").write_text(render_liveoak(workload))
    (directory / "nested_check.lo").write_text(render_liveoak("nested", NESTED_CHECK))
    for sites, case in zip(SITE_COUNTS, SWEEP_CASES):
        (directory / f"{case}.lo").write_text(render_sweep(sites))
    (directory / "two_branch_check.lo").write_text(render_two_branch_check())
    for sites, case in zip(SITE_COUNTS, SEQUENTIAL_CASES):
        (directory / f"{case}.lo").write_text(render_sequential(sites))
    for lifetime, (batches, items) in LIFETIMES.items():
        for case in CASES:
            fixture = render_liveoak(case, batches=batches, items=items)
            (directory / f"{case}_{lifetime}.lo").write_text(fixture)
