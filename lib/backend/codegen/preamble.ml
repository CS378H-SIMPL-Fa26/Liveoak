open Wasm

let scratch = "lo.scratch"

(* Digits are written backwards into the scratch buffer (at most ten, plus
   a sign) and handed to the host. The magnitude is unsigned so INT_MIN
   needs no special case. Locals: 1 the cursor, 2 the magnitude. *)
let stderr_int : Func.t =
  let negative = [ Instr.Local_get 0; Instr.int 0; Lt_s ] in
  {
    symbol = "lo.stderr.int";
    signature = { params = 1; results = 0 };
    locals = 2;
    body =
      [
        Instr.Address scratch;
        Instr.int 12;
        Add;
        Local_set 1;
        Local_get 0;
        Local_set 2;
      ]
      @ negative
      @ [ Instr.If (Unit, [ Instr.int 0; Local_get 0; Sub; Local_set 2 ], []) ]
      @ [
          Instr.Loop
            [
              Local_get 1;
              Instr.int 1;
              Sub;
              Local_tee 1;
              Local_get 2;
              Instr.int 10;
              Rem_u;
              Instr.int (Char.code '0');
              Add;
              Store8 0;
              Local_get 2;
              Instr.int 10;
              Div_u;
              Local_tee 2;
              Br_if 0;
            ];
        ]
      @ negative
      @ [
          Instr.If
            ( Unit,
              [
                Local_get 1;
                Instr.int 1;
                Sub;
                Local_tee 1;
                Instr.int (Char.code '-');
                Store8 0;
              ],
              [] );
        ]
      @ [
          Instr.Local_get 1;
          Address scratch;
          Instr.int 12;
          Add;
          Local_get 1;
          Sub;
          Call "host_write_stderr";
        ];
  }

let helpers = [ stderr_int ]

let singleton symbol cls fields =
  {
    Data.symbol;
    section = Data;
    contents =
      Address (Abi_constants.class_symbol cls) :: Int32 0 :: Int32 0 :: fields;
  }

let data =
  [
    singleton (Abi_constants.global_symbol In) "Input" [];
    singleton (Abi_constants.global_symbol Out) "Output" [ Int32 0 ];
    singleton (Abi_constants.global_symbol Err) "Output" [ Int32 1 ];
    {
      symbol = scratch;
      section = Data;
      contents = [ Bytes (String.make 12 '\000') ];
    };
  ]
