(lang dune 3.23)
(cram enable)

(generate_opam_files true)

(implicit_transitive_deps false)

(authors "CS378H Group 1 <email@gmail.com>")
(maintainers "CS378H Group 1 <email@gmail.com>")

(package
 (name liveoak)
 (synopsis "The LiveOak compiler")
 (depends
  (ocaml (= 5.4.0))
  (dune (>= 3.23))
  core
  core_unix
  ppx_let))
