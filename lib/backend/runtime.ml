open Liveoak_wasm

let entry_points =
  [
    ("lo_runtime_init", 0, 0);
    ("lo_runtime_shutdown", 0, 0);
    ("lo_alloc", 1, 1);
    ("lo_push_frame", 1, 0);
    ("lo_pop_frame", 0, 0);
    ("lo_gc_write_barrier", 3, 0);
    ("lo_abort_null_receiver", 2, 0);
    ("lo_string_new", 2, 1);
    ("lo_string_concat", 2, 1);
    ("lo_string_repeat", 2, 1);
    ("lo_string_compare", 2, 1);
    ("lo_string_reverse", 1, 1);
    ("lo_print_int", 1, 0);
    ("lo_print_bool", 1, 0);
    ("lo_print_string", 1, 0);
    ("lo_println", 0, 0);
    ("lo_read_int", 0, 1);
    ("lo_read_bool", 0, 1);
    ("lo_read_string", 0, 1);
    ("lo_eof", 0, 1);
  ]

(* LiveOak division returns -1 for a zero divisor and wraps INT_MIN / -1.
   Remainder needs only the zero-divisor override: x % 0 returns x. *)
let idiv : Func.t =
  {
    symbol = "lo.idiv";
    signature = { params = 2; results = 1 };
    locals = 0;
    body =
      [
        Local_get 1;
        Eqz;
        If
          ( I32,
            [ Instr.int (-1) ],
            [
              Local_get 0;
              Const Int32.min_int;
              Eq;
              Local_get 1;
              Instr.int (-1);
              Eq;
              And;
              If (I32, [ Local_get 0 ], [ Local_get 0; Local_get 1; Div_s ]);
            ] );
      ];
  }

let imod : Func.t =
  {
    symbol = "lo.imod";
    signature = { params = 2; results = 1 };
    locals = 0;
    body =
      [
        Local_get 1;
        Eqz;
        If (I32, [ Local_get 0 ], [ Local_get 0; Local_get 1; Rem_s ]);
      ];
  }

let helpers = [ idiv; imod ]

let declarations =
  List.map
    (fun (symbol, params, results) ->
      Decl.Functype (symbol, { params; results }))
    entry_points
  @ [
      Decl.Import
        {
          symbol = "host_write_stderr";
          module_ = "host";
          name = "host_write_stderr";
          signature = { params = 2; results = 0 };
        };
      Global Abi.stack_pointer;
    ]
  @ List.map (fun (f : Func.t) -> Decl.Functype (f.symbol, f.signature)) helpers
