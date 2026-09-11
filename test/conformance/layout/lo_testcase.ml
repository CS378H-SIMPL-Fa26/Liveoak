open Core
open Or_error.Let_syntax

module Level = struct
  type t = LO_2 | LO_3 | LO_4 [@@deriving equal, compare, sexp, enumerate]

  let to_string = function LO_2 -> "LO-2" | LO_3 -> "LO-3" | LO_4 -> "LO-4"

  let of_string s =
    match
      List.find all ~f:(fun level ->
          String.equal (to_string level) (String.uppercase s))
    with
    | Some level -> level
    | None -> failwithf "unknown level %S (LO-2|LO-3|LO-4)" s ()
end

module Category = struct
  type exit_code = Code of int | Wasm_trap [@@deriving sexp]

  type t =
    | Valid of { return_value : int }
    | Invalid of { error_code : string option }
    | Runtime_abort of { exit : exit_code; stderr_substring : string option }
  [@@deriving sexp]

  let short = function
    | Valid _ -> "Val"
    | Invalid _ -> "Inv"
    | Runtime_abort _ -> "Abt"

  (* The "// key: value" lines at the top of [source], keys lowercased. Other
     comment lines (author, prose) are dropped. *)
  let header (source : string) : (string * string) list =
    let lines = List.map (String.split_lines source) ~f:String.strip in
    let comments = List.take_while lines ~f:(String.is_prefix ~prefix:"//") in
    List.filter_map comments ~f:(fun line ->
        match
          String.lsplit2 (String.chop_prefix_exn line ~prefix:"//") ~on:':'
        with
        | Some (key, value) ->
            Some (String.lowercase (String.strip key), String.strip value)
        | None -> None)

  let line_value header key = List.Assoc.find header key ~equal:String.equal

  let int_value header key =
    match line_value header key with
    | None -> Or_error.errorf "no header line %S" key
    | Some value -> (
        match Stdlib.int_of_string_opt value with
        | Some n -> Ok n
        | None -> Or_error.errorf "bad header value %S for %S" value key)

  (* Each category's own lines. A header carrying another category's line is
     misfiled, so each reader rejects it before reading its own. *)
  let return_value_keys = [ "main return value"; "main method return value" ]
  let compile_error_keys = [ "expected compile error" ]
  let abort_keys = [ "expected exit code"; "expected stderr substring" ]

  let reject_foreign header ~own ~category =
    let all = return_value_keys @ compile_error_keys @ abort_keys in
    let foreign =
      List.filter all ~f:(fun key -> not (List.mem own key ~equal:String.equal))
    in
    let present key =
      match line_value header key with Some _ -> true | None -> false
    in
    match List.find foreign ~f:present with
    | Some key ->
        Or_error.errorf "header line %S does not belong in %s" key category
    | None -> Ok ()

  let valid_of_header (source : string) : t Or_error.t =
    let header = header source in
    let%bind () =
      reject_foreign header ~own:return_value_keys ~category:"ValidPrograms"
    in
    (* LO-2 wrote "main return value", LO-3 "main method return value" *)
    let key =
      match line_value header "main return value" with
      | Some _ -> "main return value"
      | None -> "main method return value"
    in
    let%map return_value = int_value header key in
    Valid { return_value }

  let invalid_of_header (source : string) : t Or_error.t =
    let header = header source in
    let%map () =
      reject_foreign header ~own:compile_error_keys ~category:"InvalidPrograms"
    in
    (* tests that predate the error-code vocabulary have no code line: any rejection will do *)
    Invalid { error_code = line_value header "expected compile error" }

  let runtime_abort_of_header (source : string) : t Or_error.t =
    let header = header source in
    let%bind () =
      reject_foreign header ~own:abort_keys ~category:"RuntimeAbortPrograms"
    in
    let stderr_substring = line_value header "expected stderr substring" in
    match line_value header "expected exit code" with
    | Some "wasm-trap" ->
        Ok (Runtime_abort { exit = Wasm_trap; stderr_substring })
    | _ ->
        let%map code = int_value header "expected exit code" in
        Runtime_abort { exit = Code code; stderr_substring }
end

type t = {
  level : Level.t;
  name : string;
  source : string;
  category : Category.t;
  input : string option;
  expected_out : string option;
}

let path t =
  Level.to_string t.level
  ^/ Filename.basename (Filename.dirname t.source)
  ^/ t.name

let label t =
  sprintf "%s/%s" (Level.to_string t.level) (Category.short t.category)
