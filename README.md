# LiveOak

Group 1: Ravi Tej Guntuku, Arnav Jain, Emily Liang, Abhinav Peri, Oleg Pittman, Noah Schell

P5 adds stackless generators and coroutines to LiveOak. The compiler supports
them in the interpreter, on x86-64 Linux, and on WebAssembly. Use `-lo5` to
enable the syntax. The [LO-5 FSD](lo5-fsd.md) specifies the language and links
its rules to the bundled tests.

## Run the P5 feature tests

Build the image as `liveoak-course:p5` using [SETUP.MD](SETUP.MD), then run:

```sh
docker run --rm --platform=linux/amd64 liveoak-course:p5
```

The default command runs all 54 LO-5 cases in `check`, `interpret`,
`native`, and `wasm` modes. The image prints the summary to the
terminal. After the checks pass, you can [replace the old image tag](SETUP.MD#replace-the-old-image).
To save the report on the host, see [SETUP.MD](SETUP.MD#build-the-docker-image).

## Open a compiler shell

```sh
docker run --rm -it --platform=linux/amd64 liveoak-course:p5 bash
```

The shell starts in `/work` with the test programs and the tools on
`PATH`. To compile your own files, add `-v "$PWD:/input:ro"` before the
image name and refer to them under `/input` inside the shell.

## Compile and run a P5 program

Use the bundled dining philosophers program and its five-philosopher input
on either target. The program first reports a deadlock when each philosopher
takes the left fork first. It then tries taking the lower-numbered fork
first, prints each meal, and ends with `Everyone ate` and exit status **0**.

```sh
src=test/programs/LO-5/ValidPrograms/test_16_dining_philosophers.lo
input="${src%.lo}.input.txt"
out=/tmp/liveoak-example
mkdir -p "$out"
liveoakc check -lo5 "$src"
```

**x86-64 Linux**

```sh
liveoakc native-compile -lo5 "$src" -runtime-lib "$LO_NATIVE_RUNTIME_LIB" \
  -o "$out/dining_philosophers" &&
  "$out/dining_philosophers" < "$input"
echo "Exit status: $?"
```

**WebAssembly**

```sh
liveoakc compile -lo5 "$src" -o "$out/dining_philosophers.o" &&
  wasm-ld --no-entry --export=lo_entry --allow-undefined \
    "$out/dining_philosophers.o" "$LO_RUNTIME_LIB" \
    -o "$out/dining_philosophers.wasm" &&
  wasmrun "$out/dining_philosophers.wasm" < "$input"
echo "Exit status: $?"
```

For the reference interpreter, run `liveoakc interpret -lo5 "$src" < "$input"`.
On normal completion, the shell reports the low eight
bits of `Main.main()`'s return value. Compile-time rejection from `check`
exits 1 and prints an `E_...` code to stderr. Runtime errors print their
diagnostic to stderr and exit with a numbered status. On Wasm the guest
traps and the bundled `wasmrun` maps that trap to the corresponding status.

## liveoakc options

Run `liveoakc help` for the command list or `liveoakc COMMAND -help` for a
command's options. LO-4 is the default. Pass `-lo5` (also `--lo5`) after the
subcommand on every invocation that processes LO-5 source.

| Command | Use |
| --- | --- |
| `check -lo5 FILE` | Parse and type-check without running the program. |
| `interpret -lo5 FILE` | Execute with the interpreter. |
| `loir -lo5 FILE` | Emit LOIR for inspection. |
| `native-asm -lo5 FILE` | Emit GNU assembler Intel-syntax x86-64 assembly to stdout. |
| `native-compile -lo5 FILE -runtime-lib ARCHIVE -o EXE` | Assemble and link an x86-64 executable. |
| `asm -lo5 FILE` | Emit Wasm assembly to stdout. |
| `compile -lo5 FILE -o OBJ` | Produce a relocatable Wasm object for linking. |

Use `-dump-after PASS` (repeatable, or `-dump-after all`),
`-dump-on-error`, and `-stop-after PASS` on pipeline commands to inspect
intermediate stages. Dumps go to stderr. Use `-g` on native assembly or
compilation to emit source debug information. Generator types and suspended
frames are outside the debugger's documented support.
