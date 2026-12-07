#!/usr/bin/env bash
# =============================================================================
# CS 378H — P5 LO-5 feature contract
# =============================================================================
# The functions of p5-grading-contract.sh (lo-build, lo-check, lo-compile,
# lo-wasmrun, lo-emit-asm, lo-dump-ir), for LO-5 programs. In the course
# grading image (lo-testing/docker), from the submission root:
#
#     $ docker run --rm -it -v "$PWD:/work" cs378h:latest bash
#     $ source p5-lo5-grading-contract.sh
#     $ lo-build
#     $ lo-check prog.lo
#     $ lo-compile prog.lo /tmp/prog.wasm && lo-wasmrun /tmp/prog.wasm < input
#     $ lo-emit-asm prog.lo /tmp/prog.s && as --64 -o /tmp/prog.o /tmp/prog.s &&
#         cc -no-pie -o /tmp/prog /tmp/prog.o "$LO_RUNTIME_NATIVE_LIB" \
#           -lpthread -ldl -lm && /tmp/prog < input
#
# Differences from p5-grading-contract.sh:
#   * Every compiler invocation passes -lo5, which makes `gen` and `yield`
#     keywords. Nothing else in the compiler depends on the flag.
#   * lo-build also builds the bundled wasmrun (runtime/tools/wasmrun), and
#     lo-wasmrun runs it. The course wasmrun exits 134 on the generator aborts;
#     the bundled one is the course wasmrun plus their exit codes 103, 104
#     and 105. Building it fetches wasmtime from crates.io.
# =============================================================================

source "$(dirname "${BASH_SOURCE[0]}")/p5-grading-contract.sh"

LO_WASMRUN="$LO_RUNTIME_DIR/tools/wasmrun/target/release/wasmrun"

# Keep the regression lo-build under another name; the lo-build below extends it.
eval "lo-regression-build() $(declare -f lo-build | tail -n +2)"

lo-build() {
    lo-regression-build || return 1
    cargo build --locked --release \
        --manifest-path "$LO_RUNTIME_DIR/tools/wasmrun/Cargo.toml" || return 1
    test -x "$LO_WASMRUN"
}

lo-check() {
    "$LO_BIN" check -lo5 "$1"
}

lo-compile() {
    local src="$1" out="$2"
    local obj rc
    obj="$(mktemp "${TMPDIR:-/tmp}/liveoak-p5.XXXXXX")" || return 1
    "$LO_BIN" compile -lo5 "$src" -o "$obj" || { rc=$?; rm -f "$obj"; return $rc; }
    rc=0
    wasm-ld --no-entry --export=lo_entry --allow-undefined \
        "$obj" "$LO_RUNTIME_WASM_LIB" -o "$out" || rc=$?
    rm -f "$obj"
    return $rc
}

lo-wasmrun() {
    "$LO_WASMRUN" "$1"
}

lo-emit-asm() {
    local src="$1" out="$2"
    local rc
    "$LO_BIN" native-asm -lo5 "$src" > "$out" || { rc=$?; rm -f "$out"; return $rc; }
}

lo-dump-ir() {
    "$LO_BIN" loir -lo5 "$1"
}
