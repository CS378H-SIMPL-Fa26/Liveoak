type t =
  | Functype of string * Signature.t
  | Import of {
      symbol : string;
      module_ : string;
      name : string;
      signature : Signature.t;
    }
  | Global of string

let functype symbol signature =
  ".functype " ^ symbol ^ " " ^ Signature.to_string signature

let to_lines = function
  | Functype (symbol, signature) -> [ functype symbol signature ]
  | Import { symbol; module_; name; signature } ->
      [
        functype symbol signature;
        Printf.sprintf ".import_module %s, %s" symbol module_;
        Printf.sprintf ".import_name %s, %s" symbol name;
      ]
  | Global name -> [ Printf.sprintf ".globaltype %s, i32" name ]
