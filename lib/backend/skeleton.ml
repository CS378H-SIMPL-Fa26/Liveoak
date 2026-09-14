(* The skeleton every object is built on, whatever the program, in the
   order an object is laid out: the declarations of the runtime's entry
   points, the host's stderr import and the linker's stack pointer; the
   exported entry and lo.start it hands over to, and the helper functions
   that make LO's total division out of wasm's partial one and format
   integers for stderr; the pre-bound
   in, out and err, static
   objects outside the collected heap; and the object they make, which
   Emit.program appends the program's classes and literals to. *)

open Wasm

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
    ("lo_abort_null_receiver", 2, 0);
    ("lo_cast_check", 2, 1);
    ("lo_instanceof", 2, 1);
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

let declarations : Decl.t list =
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
      Global Abi_constants.stack_pointer;
    ]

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

(* Digits are written backwards into the scratch buffer (at most ten, plus
   a sign) and handed to the host. The magnitude is unsigned so INT_MIN
   needs no special case. Locals: 1 the cursor, 2 the magnitude. *)
let stderr_int : Func.t =
  {
    symbol = "lo.stderr.int";
    signature = { params = 1; results = 0 };
    locals = 2;
    body =
      Body.lines
        {|
        i32.const lo.scratch
        i32.const 12
        i32.add
        local.set 1
        local.get 0
        local.set 2
        local.get 0
        i32.const 0
        i32.lt_s
        if
        i32.const 0
        local.get 0
        i32.sub
        local.set 2
        end_if
        loop
        local.get 1
        i32.const 1
        i32.sub
        local.tee 1
        local.get 2
        i32.const 10
        i32.rem_u
        i32.const 48
        i32.add
        i32.store8 0
        local.get 2
        i32.const 10
        i32.div_u
        local.tee 2
        br_if 0
        end_loop
        local.get 0
        i32.const 0
        i32.lt_s
        if
        local.get 1
        i32.const 1
        i32.sub
        local.tee 1
        i32.const 45
        i32.store8 0
        end_if
        local.get 1
        i32.const lo.scratch
        i32.const 12
        i32.add
        local.get 1
        i32.sub
        call host_write_stderr
        |};
  }

(* lo.start: construct Main with its zero-argument constructor — the entry
   check proved both exist — call main, and return its result. A framed
   function like any other, its one root holding the Main object across its
   constructor. *)
let start : Func.t =
  let frame = Frame.of_entry () in
  let main, _ = Frame.temporary frame Frame.start (TClass "Main") in
  Frame.define frame
    (Frame.write frame (Frame.result frame)
       (Frame.write frame main
          [ "i32.const " ^ Abi_constants.class_symbol "Main"; "call lo_alloc" ]
       @ Frame.read frame main
       @ [ "call " ^ Abi_constants.constructor_symbol ~owner:"Main" 0 ]
       @ Frame.read frame main
       @ [ "call " ^ Abi_constants.method_symbol ~owner:"Main" "main" ])
    @ [ "br 0" (* leave the body's block: return *) ])

(* The exported entry: initialize the runtime before anything else (ABI
   §3.6), then hand over to lo.start. *)
let entry : Func.t =
  {
    symbol = "lo_entry";
    signature = { params = 0; results = 1 };
    locals = 0;
    body = [ "call lo_runtime_init"; "call lo.start" ];
  }

let functions : Func.t list = [ entry; start; idiv; imod; stderr_int ]

(* -------------------------------------------------------------------- *)
(* 3. Data                                                              *)
(* -------------------------------------------------------------------- *)

(* An instance of a preamble class, outside the heap: the header, then for
   Output its stream field. *)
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
    {
      symbol = "lo.scratch";
      section = Data;
      contents = [ Bytes (String.make 12 '\000') ];
    };
  ]

(* -------------------------------------------------------------------- *)
(* 4. The object                                                        *)
(* -------------------------------------------------------------------- *)

let assembly : Assembly.t = { declarations; functions; data }
