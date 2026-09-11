open Core

type t = {
  source : string;
  input : string option;
  expected_out : string option;
}

let name t = String.chop_suffix_exn (Filename.basename t.source) ~suffix:".lo"

let of_path (source : string) : t =
  let stem = String.chop_suffix_exn source ~suffix:".lo" in
  let fixture ext =
    if Sys_unix.file_exists_exn (stem ^ ext) then Some (stem ^ ext) else None
  in
  {
    source;
    input = fixture ".input.txt";
    expected_out = fixture ".expected.out";
  }

let testcase ~(level : Lo_testcase.Level.t)
    ~(of_header : string -> Lo_testcase.Category.t Or_error.t) (t : t) :
    Lo_testcase.t Or_error.t =
  match of_header (In_channel.read_all t.source) with
  | Error error -> Or_error.errorf "%s: %s" t.source (Error.to_string_hum error)
  | Ok category ->
      Ok
        {
          level;
          name = name t;
          source = t.source;
          category;
          input = t.input;
          expected_out = t.expected_out;
        }
