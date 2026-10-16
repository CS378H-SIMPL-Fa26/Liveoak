{
  description = "LiveOak compiler — OCaml development environment";

  # Two nixpkgs pins, because no single one satisfies every constraint the
  # project declares:
  #
  #   dune-project  (ocaml (= 5.4.0))   -> only nixos-25.11 has OCaml 5.4.0
  #   dune-project  (lang dune 3.23)    -> only unstable has dune >= 3.23
  #   .ocamlformat  version = 0.29.0    -> only unstable has ocamlformat 0.29.0
  #
  # The compiler and everything linked against compiler-libs (ocaml-lsp,
  # merlin, utop, odoc, findlib) come from the 25.11 set so they match OCaml
  # 5.4.0 exactly. dune and ocamlformat are standalone executables that shell
  # out to whatever compiler is on PATH, so taking them from unstable is safe.
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    nixpkgs-tools.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Stable Rust with the wasm32 target, as lo-runtime's own flake pins it:
    # nixpkgs' rustc ships no wasm32 standard library.
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The course runtime repository, for wasmrun, the host harness that runs
    # a linked module. (The runtime crate itself is the submodule at runtime.)
    lo-runtime = {
      url = "git+ssh://git@github.com/CS378H-SIMPL-Fa26/lo-runtime.git";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };
  };

  outputs = { self, nixpkgs, nixpkgs-tools, rust-overlay, lo-runtime }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f:
        nixpkgs.lib.genAttrs systems (system:
          let pkgs = import nixpkgs { inherit system; overlays = [ rust-overlay.overlays.default ]; };
          in f {
            inherit pkgs;
            tools = import nixpkgs-tools { inherit system; };
            wasmrun = lo-runtime.packages.${system}.wasmrun;
            rust = pkgs.rust-bin.stable.latest.default.override {
              targets = [ "wasm32-unknown-unknown" ];
            };
          });
    in
    {
      devShells = forAllSystems ({ pkgs, tools, rust, wasmrun }:
        let
          # OCaml 5.4.0, as pinned by dune-project / liveoak.opam.
          ocamlPackages = pkgs.ocaml-ng.ocamlPackages_5_4;
          toolPackages = tools.ocaml-ng.ocamlPackages_5_4;
        in
        {
          default = pkgs.mkShell {
            name = "liveoak";

            packages = [
              # compiler + anything built against it
              ocamlPackages.ocaml # 5.4.0
              ocamlPackages.findlib
              ocamlPackages.ocaml-lsp
              ocamlPackages.merlin
              ocamlPackages.odoc
              ocamlPackages.utop

              # project dependencies (see dune-project `depends`)
              ocamlPackages.core # Command-based CLI in bin/main.ml
              ocamlPackages.core_unix # Command_unix.run
              ocamlPackages.ppx_let # [%map_open.Command] in bin/main.ml

              # the conformance runner (test/conformance). Its dune stanzas are
              # (optional) so the grading image, which lacks these, still
              # builds the compiler; that also means a missing library here
              # silently drops the runner rather than failing the build, so
              # name everything it needs rather than rely on what utop or
              # core happen to pull in.
              ocamlPackages.lwt
              ocamlPackages.lambda-term # brings zed
              ocamlPackages.ppx_sexp_conv
              ocamlPackages.ppx_compare
              ocamlPackages.ppx_enumerate

              # standalone tools, version-pinned by the project
              toolPackages.dune_3 # 3.23.1, dune-project needs >= 3.23
              toolPackages.ocamlformat # 0.29.0, matches .ocamlformat

              # the WebAssembly toolchain. `liveoakc compile` assembles with the
              # shell's clang (the wrapped host compiler assembles wasm32 .s
              # fine, and ocamlopt needs that same wrapped clang to link, so no
              # unwrapped one goes on PATH); wasm-ld links the object against
              # the runtime archive; cargo builds that archive from runtime/rust.
              # wasmrun, from lo-runtime's flake, runs the result.
              pkgs.lld # wasm-ld
              rust # cargo/rustc with the wasm32-unknown-unknown target
              wasmrun
            ];

            shellHook = ''
              echo "liveoak: ocaml $(ocaml -vnum), dune $(dune --version), ocamlformat $(ocamlformat --version), $(rustc --version | cut -d' ' -f1-2), wasm-ld $(wasm-ld --version | grep -o 'LLD [0-9.]*')"
            '';
          };
        });

      formatter = forAllSystems ({ pkgs, ... }: pkgs.nixfmt-rfc-style);
    };
}
