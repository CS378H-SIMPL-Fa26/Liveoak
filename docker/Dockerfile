# syntax=docker/dockerfile:1
# CS 378H course environment.
# Build from the repository root:
# docker build --platform=linux/amd64 -t liveoak-course docker/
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

ARG WASMRUN_GIT=https://github.com/CS378H-Master/lo-runtime
RUN cargo install --git "${WASMRUN_GIT}" wasmrun --root /usr/local \
    && command -v wasmrun

WORKDIR /work

# Liveoak additions: OCaml matches dune-project; the optional runner needs
# Lwt, lambda-term and zed in addition to the compiler's dependencies.
FROM course AS liveoak
RUN apt-get update && apt-get install -y --no-install-recommends \
        opam m4 pkg-config unzip bubblewrap libgmp-dev \
    && rm -rf /var/lib/apt/lists/*

RUN opam init --disable-sandboxing --bare -y \
    && opam switch create liveoak ocaml-base-compiler.5.4.0 -y \
    && opam install --switch=liveoak -y 'dune>=3.23' \
        core core_unix ppx_let lwt lambda-term zed \
        ppx_sexp_conv ppx_compare ppx_enumerate

ENTRYPOINT ["opam", "exec", "--switch=liveoak", "--"]
CMD ["bash"]
