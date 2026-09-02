import Foundation
import PDFKit

struct Section {
  let file: String
  let title: String
  let pages: ClosedRange<Int>
}

let sections = [
  Section(file: "glossary.md", title: "Glossary and abbreviations", pages: 6...10),
  Section(file: "grammar.md", title: "Unified grammar", pages: 12...13),
  Section(file: "liveoak-2.md", title: "LiveOak-2 reference", pages: 14...18),
  Section(file: "liveoak-3.md", title: "LiveOak-3 reference", pages: 19...29),
  Section(file: "liveoak-4.md", title: "LiveOak-4 reference", pages: 30...40),
  Section(file: "error-codes.md", title: "Error-code vocabulary", pages: 41...45),
  Section(file: "runtime-abi.md", title: "Runtime ABI", pages: 47...56),
  Section(file: "wasm-backend.md", title: "WebAssembly back end", pages: 58...64),
  Section(file: "x86-64-backend.md", title: "Native x86-64 back end", pages: 65...73),
  Section(file: "dwarf.md", title: "DWARF subset reference", pages: 75...83),
  Section(file: "per-level-grammars.md", title: "Per-level grammars", pages: 85...92),
]

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let source = root.appendingPathComponent("docs/language/LO-language-reference.pdf")
let destination = root.appendingPathComponent("docs/language/extracted")

guard let document = PDFDocument(url: source) else {
  fatalError("could not open \(source.path)")
}

try FileManager.default.createDirectory(
  at: destination, withIntermediateDirectories: true)

for section in sections {
  var output = """
    # \(section.title)

    > Derived text for search and navigation. The PDF is authoritative. Physical
    > PDF pages \(section.pages.lowerBound)–\(section.pages.upperBound).

    """

  for pageNumber in section.pages {
    guard pageNumber <= document.pageCount,
      let page = document.page(at: pageNumber - 1)
    else {
      fatalError("missing PDF page \(pageNumber)")
    }
    output += "\n<!-- PDF page \(pageNumber) -->\n\n"
    output += page.string ?? ""
    output += "\n"
  }

  let target = destination.appendingPathComponent(section.file)
  try output.write(to: target, atomically: true, encoding: .utf8)
}
