# syntax=docker/dockerfile:1
# Build from the repository root:
# docker build --platform=linux/amd64 -f docker/Dockerfile -t liveoak-course:p5 .
# Run every LO-5 test in check, interpret, native, and wasm modes; -v saves the
# report to test-outputs/p5/summary.txt:
# docker run --rm -v "$PWD/test-outputs:/results" liveoak-course:p5
# Open a shell with liveoakc, lo_test_runner, and wasmrun on PATH:
# docker run --rm -it liveoak-course:p5 bash
# AMD64 is required for the native backend, including on Apple Silicon.
FROM --platform=linux/amd64 debian:bookworm-slim AS course

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential binutils gcc cmake git clang lld llvm curl \
        ca-certificates xz-utils \
    && rm -rf /var/lib/apt/lists/*

ENV RUSTUP_HOME=/opt/rustup \
    CARGO_HOME=/opt/cargo \
    PATH=/opt/cargo/bin:$PATH
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
        | sh -s -- -y --default-toolchain stable --profile minimal \
    && rustup target add wasm32-unknown-unknown \
    && rustc --version

ARG ZIG_VERSION=0.13.0
RUN curl -fsSL "https://ziglang.org/download/${ZIG_VERSION}/zig-linux-x86_64-${ZIG_VERSION}.tar.xz" \
        | tar -xJ -C /opt \
    && ln -s "/opt/zig-linux-x86_64-${ZIG_VERSION}/zig" /usr/local/bin/zig \
    && zig version

WORKDIR /work

FROM course AS runtime-build
COPY runtime/rust/ /src/runtime/rust/
COPY runtime/tools/wasmrun/ /src/runtime/tools/wasmrun/
RUN cargo build --locked --release --lib --target-dir /build/runtime \
        --manifest-path /src/runtime/rust/Cargo.toml \
    && cargo build --locked --release --lib --target-dir /build/runtime \
        --manifest-path /src/runtime/rust/Cargo.toml --target wasm32-unknown-unknown \
    && cargo build --locked --release --target-dir /build/host \
        --manifest-path /src/runtime/tools/wasmrun/Cargo.toml

FROM course AS liveoak
RUN apt-get update && apt-get install -y --no-install-recommends \
        opam m4 pkg-config unzip bubblewrap libgmp-dev \
    && rm -rf /var/lib/apt/lists/*

RUN opam init --disable-sandboxing --bare -y \
    && opam switch create liveoak ocaml-base-compiler.5.4.0 -y \
    && opam install --switch=liveoak -y 'dune>=3.23' \
        core core_unix ppx_let lwt lambda-term zed \
        ppx_sexp_conv ppx_compare ppx_enumerate

COPY --from=runtime-build /build/runtime/release/liblo_runtime.a /opt/liveoak/native/liblo_runtime.a
COPY --from=runtime-build /build/runtime/wasm32-unknown-unknown/release/liblo_runtime.a /opt/liveoak/wasm/liblo_runtime.a
COPY --from=runtime-build /build/host/release/wasmrun /usr/local/bin/wasmrun
ENV LO_NATIVE_RUNTIME_LIB=/opt/liveoak/native/liblo_runtime.a \
    LO_RUNTIME_LIB=/opt/liveoak/wasm/liblo_runtime.a

COPY dune-project liveoak.opam ./
COPY bin/ bin/
COPY lib/ lib/
COPY test/conformance/ test/conformance/
RUN opam exec --switch=liveoak -- dune build --profile release \
        ./bin/main.exe ./bin/lo_test_runner.exe \
    && install _build/default/bin/main.exe /usr/local/bin/liveoakc \
    && install _build/default/bin/lo_test_runner.exe /usr/local/bin/lo_test_runner \
    && rm -rf _build

COPY test/programs/ test/programs/

ENTRYPOINT ["opam", "exec", "--switch=liveoak", "--"]
CMD ["lo_test_runner", "--tests", "test/programs", "--level", "LO-5", "--mode", "check,interpret,native,wasm", "--no-docker", "--no-tui", "--out", "/results/p5"]
