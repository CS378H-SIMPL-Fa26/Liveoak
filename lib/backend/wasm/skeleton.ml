(* What every object is built on, whatever the program: declarations,
   functions, data, and the object they make. *)

open Assembly

(* -------------------------------------------------------------------- *)
(* 1. Declarations                                                      *)
(* -------------------------------------------------------------------- *)

let entry_points =
  [
    ("lo_runtime_init", 0, 0);
    ("lo_runtime_shutdown", 0, 0);
    ("lo_alloc", 1, 1);
    ("lo_push_frame", 1, 0);
    ("lo_pop_frame", 0, 0);
    ("lo_gc_write_barrier", 3, 0);
    ("lo_gc_register_static", 1, 0);
    ("lo_abort_null_receiver", 2, 0);
    ("lo_abort_generator_exhausted", 0, 0);
    ("lo_abort_generator_running", 0, 0);
    ("lo_abort_generator_unstarted", 0, 0);
    ("lo_cast_check", 2, 1);
    ("lo_instanceof", 2, 1);
    ("lo_string_new", 2, 1);
    ("lo_string_concat", 2, 1);
    ("lo_string_repeat", 2, 1);
    ("lo_string_compare", 2, 1);
    ("lo_string_reverse", 1, 1);
    ("lo_print_int", 2, 0);
    ("lo_print_bool", 2, 0);
    ("lo_print_string", 2, 0);
    ("lo_println", 1, 0);
    ("lo_read_int", 0, 1);
    ("lo_read_bool", 0, 1);
    ("lo_read_string", 0, 1);
    ("lo_eof", 0, 1);
  ]

let declarations : Decl.t list =
  List.map
    (fun (symbol, params, results) ->
      Decl.Functype (symbol, { params; results }))
    entry_points
  @ [ Global Abi_constants.stack_pointer ]

(* -------------------------------------------------------------------- *)
(* 2. Functions                                                         *)
(* -------------------------------------------------------------------- *)

(* LiveOak division returns -1 for a zero divisor and wraps INT_MIN / -1.
   Remainder needs only the zero-divisor override: x % 0 returns x. *)
let idiv : Func.t =
  {
    symbol = "lo.idiv";
    signature = { params = 2; results = 1 };
    locals = 0;
    body =
      Body.lines
        {|
        local.get 1
        i32.eqz
        if i32
        i32.const -1
        else
        local.get 0
        i32.const -2147483648
        i32.eq
        local.get 1
        i32.const -1
        i32.eq
        i32.and
        if i32
        local.get 0
        else
        local.get 0
        local.get 1
        i32.div_s
        end_if
        end_if
        |};
  }

let imod : Func.t =
  {
    symbol = "lo.imod";
    signature = { params = 2; results = 1 };
    locals = 0;
    body =
      Body.lines
        {|
        local.get 1
        i32.eqz
        if i32
        local.get 0
        else
        local.get 0
        local.get 1
        i32.rem_s
        end_if
        |};
  }

(* Preamble bodies are deliberately absent from LOIR. These adapters contain
   no safepoint before their runtime call, so parameters can be read directly. *)
let intrinsics =
  let input (name, callee) : Func.t =
    {
      symbol = Abi_constants.method_symbol ~owner:"Input" name;
      signature = { params = 1; results = 1 };
      locals = 0;
      body = [ "call " ^ callee ];
    }
  in
  let output (name, callee, argument) : Func.t =
    {
      symbol = Abi_constants.method_symbol ~owner:"Output" name;
      signature = { params = (if argument then 2 else 1); results = 0 };
      locals = 0;
      body =
        (if argument then [ "local.get 1" ] else [])
        @ [
            "local.get 0";
            "i32.load " ^ string_of_int Abi_constants.stream_offset;
            "call " ^ callee;
          ];
    }
  in
  List.map input
    [
      ("read_int", "lo_read_int");
      ("read_bool", "lo_read_bool");
      ("read_string", "lo_read_string");
      ("eof", "lo_eof");
    ]
  @ List.map output
      [
        ("print_int", "lo_print_int", true);
        ("print_bool", "lo_print_bool", true);
        ("print_string", "lo_print_string", true);
        ("println", "lo_println", false);
      ]

(* Register compiler-owned immortal objects after runtime initialization and
   before a source function can expose them to roots or object fields. The
   runtime registers its own LO_EMPTY_STRING. Metadata and raw diagnostic bytes
   are not objects and must not be passed to lo_gc_register_static. *)
let entry static_objects : Func.t =
  {
    symbol = "lo_entry";
    signature = { params = 0; results = 1 };
    locals = 0;
    body =
      [ "call lo_runtime_init" ]
      @ List.concat_map
          (fun symbol ->
            [ "i32.const " ^ symbol; "call lo_gc_register_static" ])
          static_objects
      @ [ "call lo.start" ];
  }

(* -------------------------------------------------------------------- *)
(* 3. Data                                                              *)
(* -------------------------------------------------------------------- *)

(* A preamble instance outside the heap: the header, then Output's stream. *)
let singleton symbol cls fields =
  {
    Data.symbol;
    section = Data;
    contents =
      Address (Abi_constants.class_symbol cls) :: Int32 0 :: Int32 0 :: fields;
  }

let data : Data.t list =
  [
    singleton (Abi_constants.global_symbol In) "Input" [];
    singleton (Abi_constants.global_symbol Out) "Output" [ Int32 0 ];
    singleton (Abi_constants.global_symbol Err) "Output" [ Int32 1 ];
  ]

(* -------------------------------------------------------------------- *)
(* 4. The object                                                        *)
(* -------------------------------------------------------------------- *)

let assembly ~literals : Assembly.t =
  let static_objects =
    List.map (fun (object_ : Data.t) -> object_.symbol) data @ literals
  in
  {
    declarations;
    functions = [ entry static_objects; idiv; imod ] @ intrinsics;
    data;
  }
