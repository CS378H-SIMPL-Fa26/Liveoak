# LiveOak language reference

[`LO-language-reference.pdf`](LO-language-reference.pdf) is the authoritative
language and implementation specification. The files in `extracted/` are
derived navigation aids; if extracted text differs from the PDF, follow the
PDF.

PDF title: *LiveOak Language Reference (CS 378H, Fall 2026)*  
Physical length: 94 pages  
SHA-256: `96d7b48bab19503d32314158bfa3c6377b2bafd66f613ebc97cf7f8bc928ab39`

## Topic index

| Topic | Derived text | Physical PDF pages |
| --- | --- | ---: |
| Terms and abbreviations | [`glossary.md`](extracted/glossary.md) | 6–10 |
| Unified LO-0 through LO-4 grammar | [`grammar.md`](extracted/grammar.md) | 12–13 |
| LO-0, LO-1, and LO-2 language semantics | [`liveoak-2.md`](extracted/liveoak-2.md) | 14–18 |
| LO-3 classes and objects | [`liveoak-3.md`](extracted/liveoak-3.md) | 19–29 |
| LO-4 inheritance, casts, and `instanceof` | [`liveoak-4.md`](extracted/liveoak-4.md) | 30–40 |
| Compile errors and runtime aborts | [`error-codes.md`](extracted/error-codes.md) | 41–45 |
| Runtime ABI and object layout | [`runtime-abi.md`](extracted/runtime-abi.md) | 47–56 |
| WebAssembly code generation | [`wasm-backend.md`](extracted/wasm-backend.md) | 58–64 |
| Native x86-64 code generation | [`x86-64-backend.md`](extracted/x86-64-backend.md) | 65–73 |
| DWARF debugging subset | [`dwarf.md`](extracted/dwarf.md) | 75–83 |
| Normative grammar for each language level | [`per-level-grammars.md`](extracted/per-level-grammars.md) | 85–92 |

The PDF's printed page numbers are ten less than its physical page numbers for
most numbered chapters because of the cover and front matter. This index uses
physical PDF page numbers so PDF viewers can jump directly to them.

## Regenerating extracted text

On macOS, from the repository root:

```sh
swift docs/language/extract-reference.swift
shasum -a 256 docs/language/LO-language-reference.pdf
```

Update the recorded checksum when intentionally replacing the PDF, review the
topic boundaries, and commit the regenerated text with the new source.
