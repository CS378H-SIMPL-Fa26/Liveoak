(* Lowering the checked typed tree to WebAssembly, per the runtime ABI on
   wasm32. The modules mirror the tree: Class emits a class's functions and
   descriptor data, Method and Constructor one function each, Stmt and Expr
   their bodies, all against a Frame, the function under emission. *)

open Wasm
module T = Liveoak_sema.Typed_ast

(* The runtime ABI at the wasm pointer width: object and frame layout, the
   symbols generated code and data are named by, and which LO types are
   collector roots. *)
module Abi = struct
  let header_size = 12
  let field_offset index = header_size + (4 * index)
  let descriptor_size = 32
  let descriptor_vtable_offset = 28
  let string_length_offset = 12
  let string_data_offset = 16
  let root_offset index = 8 + (4 * index)
  let frame_size roots = (8 + (4 * roots) + 15) land lnot 15
  let stream_offset = field_offset 0

  let is_pointer : Liveoak_frontend.Ast.ty -> bool = function
    | TString | TClass _ -> true
    | TInt | TBool | TVoid -> false

  let signature_of (target : T.Method_ref.t) : Wasm.Signature.t =
    {
      params = 1 + List.length target.params;
      results = (if target.ret = TVoid then 0 else 1);
    }

  let method_symbol ~owner name = Printf.sprintf "lo.user.%s.%s" owner name

  let constructor_symbol ~owner arity =
    Printf.sprintf "lo.ctor.%s.%d" owner arity

  let class_symbol name = "lo.class." ^ name
  let vtable_symbol name = "lo.vtable." ^ name
  let pointers_symbol name = "lo.ptrs." ^ name
  let name_symbol name = "lo.name." ^ name

  let global_symbol : T.Binding.global -> string = function
    | In -> "lo.preamble.in"
    | Out -> "lo.preamble.out"
    | Err -> "lo.preamble.err"

  let empty_string = "LO_EMPTY_STRING"
  let stack_pointer = "__stack_pointer"
end

module Classes : sig
  (** The declaration pre-scan: every class is known before any body is emitted,
      so a call can find its vtable slot and a [new] its String fields. *)

  type t

  val of_program : T.Class.t list -> t

  val slot : t -> T.Method_ref.t -> int
  (** The method's index in its owner's vtable: declaration order. *)

  val string_fields : t -> string -> T.Field.t list
  val instance_size : T.Class.t -> int
end = struct
  type t = T.Class.t list

  let of_program classes = classes

  let find (classes : t) name =
    List.find (fun (c : T.Class.t) -> c.name = name) classes

  let slot classes (target : T.Method_ref.t) =
    let rec index i = function
      | [] -> invalid_arg ("Classes.slot: " ^ target.name)
      | (m : T.Method.t) :: rest ->
          if m.target.name = target.name then i else index (i + 1) rest
    in
    index 0 (find classes target.owner).methods

  let string_fields classes name =
    List.filter
      (fun (f : T.Field.t) -> f.ty = TString)
      (find classes name).fields

  let instance_size (c : T.Class.t) =
    Abi.header_size
    + (4 * List.length c.fields)
    + if c.name = "Output" then 4 else 0
end

module Literals : sig
  (** The literal bytes a program refers to: string literals, method names for
      the null-receiver abort, and the words [err] prints. Each distinct string
      is emitted once. *)

  type t

  val create : unit -> t

  val push : t -> string -> Wasm.Instr.t list
  (** Push the literal's address and byte length. *)

  val data : t -> Wasm.Data.t list
end = struct
  module String_map = Map.Make (String)

  type t = string String_map.t ref

  let create () = ref String_map.empty

  let label pool bytes =
    match String_map.find_opt bytes !pool with
    | Some label -> label
    | None ->
        let label = ".L.str." ^ Int.to_string (String_map.cardinal !pool) in
        pool := String_map.add bytes label !pool;
        label

  let push pool bytes =
    [ Instr.Address (label pool bytes); Instr.int (String.length bytes) ]

  let data pool =
    List.map
      (fun (bytes, symbol) ->
        { Data.symbol; section = Rodata; contents = [ Bytes bytes ] })
      (String_map.bindings !pool)
end

module Frame : sig
  (** One function under emission, and its shadow-stack frame.

      Pointer-typed variables live only in the frame's root slots, where the
      collector can see and update them; scalars and the frame address live in
      wasm locals. Wasm local numbering: [this] and the formals are the
      parameters, then the hoisted locals, then the frame address, then the
      scalar temporaries. *)

  type t

  val create :
    Classes.t -> Literals.t -> formals:T.Var.t list -> locals:T.Var.t list -> t

  val classes : t -> Classes.t
  val literals : t -> Literals.t

  val this : t -> Instr.t list
  (** Push the receiver. *)

  val read : t -> T.Var.t -> Instr.t list
  (** Push a formal or local. *)

  val write : t -> T.Var.t -> Instr.t list -> Instr.t list
  (** [write frame v value] stores what [value] computes into [v]. *)

  (** {1 Temporaries}

      A value parked while later operands are evaluated: in a root if it is a
      pointer, else in a wasm local. Temporaries are claimed while an operand
      list is evaluated and released once it is pushed. *)

  type held

  val hold : t -> pointer:bool -> held

  val park : t -> held -> Instr.t list -> Instr.t list
  (** [park frame h value] computes [value] and parks it in [h]. *)

  val unpark : t -> held -> Instr.t list
  (** Push the parked value. *)

  val with_temps : t -> (unit -> 'a) -> 'a
  (** Temporaries claimed while the function runs are released afterwards. *)

  val define : t -> symbol:string -> Signature.t -> Instr.t list -> Func.t
  (** The finished function: the frame is registered on entry and released after
      the body's block, which every return branches to with its value. Pointer
      formals are copied into their roots and never read from their parameters
      again. *)
end = struct
  type t = {
    classes : Classes.t;
    literals : Literals.t;
    roots : (int * int) list;  (** frame slot of a pointer variable -> root *)
    formals : int;
    locals : int;
    fixed_roots : int;  (** `this` and the pointer variables *)
    fp : int;
    mutable temp_roots : int;
    mutable max_temp_roots : int;
    mutable temp_scalars : int;
    mutable max_temp_scalars : int;
  }

  (* Roots: `this`, then every pointer formal and local. *)
  let create classes literals ~(formals : T.Var.t list) ~(locals : T.Var.t list)
      =
    let pointers = List.filter (fun (v : T.Var.t) -> Abi.is_pointer v.ty) in
    let roots =
      List.mapi
        (fun i (v : T.Var.t) -> (v.slot, i + 1))
        (pointers formals @ pointers locals)
    in
    {
      classes;
      literals;
      roots;
      formals = List.length formals;
      locals = List.length locals;
      fixed_roots = 1 + List.length roots;
      fp = 1 + List.length formals + List.length locals;
      temp_roots = 0;
      max_temp_roots = 0;
      temp_scalars = 0;
      max_temp_scalars = 0;
    }

  let classes frame = frame.classes
  let literals frame = frame.literals

  let load_root frame root =
    [ Instr.Local_get frame.fp; Load (Abi.root_offset root) ]

  let this frame = load_root frame 0

  let root_of frame (v : T.Var.t) =
    match List.assoc_opt v.slot frame.roots with
    | Some root -> root
    | None -> invalid_arg ("Frame.root_of: " ^ v.name)

  (* A variable's parameter or local is one past its slot: `this` is first. *)
  let read frame (v : T.Var.t) =
    if Abi.is_pointer v.ty then load_root frame (root_of frame v)
    else [ Instr.Local_get (v.slot + 1) ]

  let write frame (v : T.Var.t) value =
    if Abi.is_pointer v.ty then
      (Instr.Local_get frame.fp :: value)
      @ [ Instr.Store (Abi.root_offset (root_of frame v)) ]
    else value @ [ Instr.Local_set (v.slot + 1) ]

  type held = Root of int | Scalar of int

  let hold frame ~pointer =
    if pointer then (
      let root = frame.fixed_roots + frame.temp_roots in
      frame.temp_roots <- frame.temp_roots + 1;
      frame.max_temp_roots <- max frame.max_temp_roots frame.temp_roots;
      Root root)
    else
      let local = frame.fp + 1 + frame.temp_scalars in
      frame.temp_scalars <- frame.temp_scalars + 1;
      frame.max_temp_scalars <- max frame.max_temp_scalars frame.temp_scalars;
      Scalar local

  let park frame held value =
    match held with
    | Root root ->
        (Instr.Local_get frame.fp :: value)
        @ [ Instr.Store (Abi.root_offset root) ]
    | Scalar local -> value @ [ Instr.Local_set local ]

  let unpark frame = function
    | Root root -> load_root frame root
    | Scalar local -> [ Instr.Local_get local ]

  let with_temps frame emit =
    let roots = frame.temp_roots and scalars = frame.temp_scalars in
    let result = emit () in
    frame.temp_roots <- roots;
    frame.temp_scalars <- scalars;
    result

  let define frame ~symbol (signature : Signature.t) body : Func.t =
    let roots = frame.fixed_roots + frame.max_temp_roots in
    let size = Abi.frame_size roots in
    let init root =
      let value =
        match List.find_opt (fun (_, r) -> r = root) frame.roots with
        | Some (slot, _) when slot < frame.formals -> Instr.Local_get (slot + 1)
        | Some _ -> Instr.int 0
        | None -> if root = 0 then Instr.Local_get 0 else Instr.int 0
      in
      [ Instr.Local_get frame.fp; value; Store (Abi.root_offset root) ]
    in
    let prologue =
      [
        Instr.Global_get Abi.stack_pointer;
        Instr.int size;
        Sub;
        Local_tee frame.fp;
        Global_set Abi.stack_pointer;
      ]
      @ [ Instr.Local_get frame.fp; Instr.int roots; Store 4 ]
      @ List.concat_map init (List.init roots Fun.id)
      @ [ Instr.Local_get frame.fp; Call "lo_push_frame" ]
    in
    let epilogue =
      [
        Instr.Call "lo_pop_frame";
        Local_get frame.fp;
        Instr.int size;
        Add;
        Global_set Abi.stack_pointer;
      ]
    in
    let result, fallthrough =
      if signature.results = 0 then (Instr.Unit, [])
      else (I32, [ Instr.Unreachable ])
    in
    {
      symbol;
      signature;
      locals = frame.locals + 1 + frame.max_temp_scalars;
      body = prologue @ [ Instr.Block (result, body @ fallthrough) ] @ epilogue;
    }
end

(* Operand lists — a call's actuals, a binary operator's sides — evaluated left
   to right and pushed together, kept safe across collections. *)
module Operands = struct
  type emitter = Frame.t -> T.Expr.t -> Wasm.Instr.t list
  type t = Value of T.Expr.t | Parked of Frame.held

  let rec may_collect (e : T.Expr.t) =
    match e.desc with
    | Lit (LString _) | New _ | MethodCall _ -> true
    | Unary (Srev, _) | Binary ((Sconcat | Srepeat | Slt | Sgt | Seq), _, _) ->
        true
    | Lit (LInt _ | LBool _) | Var _ | This | Null -> false
    | Unary ((Ineg | Not), x) -> may_collect x
    | Binary (_, l, r) -> may_collect l || may_collect r
    | Cond (c, a, b) -> may_collect c || may_collect a || may_collect b

  let stage ?(always = false) ~expr frame operands =
    let pointer = function
      | Value (e : T.Expr.t) -> Abi.is_pointer e.ty
      | Parked _ -> true
    in
    let collects = function Value e -> may_collect e | Parked _ -> false in
    let value = function
      | Value e -> expr frame e
      | Parked h -> Frame.unpark frame h
    in
    let rec exposed = function
      | [] -> false
      | o :: rest -> (pointer o && List.exists collects rest) || exposed rest
    in
    if not (always || exposed operands) then ([], List.concat_map value operands)
    else
      let held =
        List.map (fun o -> (Frame.hold frame ~pointer:(pointer o), o)) operands
      in
      ( List.concat_map (fun (h, o) -> Frame.park frame h (value o)) held,
        List.concat_map (fun (h, _) -> Frame.unpark frame h) held )
end

(* [new C(...)]: evaluate the actuals, allocate, default the String fields, run
   the constructor, and leave the object. *)
module Construct = struct
  let emit ~expr frame (target : T.Constructor_ref.t) actuals =
    Frame.with_temps frame (fun () ->
        (* The allocation is a safepoint after the actuals, so they are parked. *)
        let stores, loads =
          Operands.stage ~always:true ~expr frame
            (List.map (fun e -> Operands.Value e) actuals)
        in
        let obj = Frame.hold frame ~pointer:true in
        let empty_string (f : T.Field.t) =
          Frame.unpark frame obj
          @ [ Instr.Address Abi.empty_string; Store (Abi.field_offset f.index) ]
        in
        stores
        @ Frame.park frame obj
            [ Instr.Address (Abi.class_symbol target.owner); Call "lo_alloc" ]
        @ List.concat_map empty_string
            (Classes.string_fields (Frame.classes frame) target.owner)
        @ Frame.unpark frame obj @ loads
        @ [
            Instr.Call
              (Abi.constructor_symbol ~owner:target.owner (List.length actuals));
          ]
        @ Frame.unpark frame obj)
end

(* A method call: receiver first, then the actuals, then the null check, then
   dispatch through the receiver's vtable. Leaves the result, if the method has
   one. *)
module Call = struct
  let emit ~expr frame ({ receiver; target; actuals } : T.Expr.call) =
    Frame.with_temps frame (fun () ->
        let self = Frame.hold frame ~pointer:true in
        let receiver = Frame.park frame self (expr frame receiver) in
        let stores, loads =
          Operands.stage ~expr frame
            (Parked self :: List.map (fun e -> Operands.Value e) actuals)
        in
        let abort =
          Literals.push (Frame.literals frame) target.name
          @ [ Instr.Call "lo_abort_null_receiver"; Unreachable ]
        in
        receiver @ stores @ Frame.unpark frame self
        @ [ Instr.Eqz; If (Unit, abort, []) ]
        @ loads @ Frame.unpark frame self
        @ [
            Instr.Load 0;
            Load Abi.descriptor_vtable_offset;
            Load (4 * Classes.slot (Frame.classes frame) target);
            Call_indirect (Abi.signature_of target);
          ])
end

(* Expressions leave one [i32] on the operand stack. *)
module Expr = struct
  let binary : T.Expr.binop -> Instr.t list = function
    | Iadd -> [ Add ]
    | Isub -> [ Sub ]
    | Imul -> [ Mul ]
    | Idiv -> [ Call "lo.idiv" ]
    | Imod -> [ Call "lo.imod" ]
    | Ilt -> [ Lt_s ]
    | Igt -> [ Gt_s ]
    | Ieq | Req -> [ Eq ]
    | And | Or -> invalid_arg "Expr.binary: short-circuit operator"
    | Sconcat -> [ Call "lo_string_concat" ]
    | Srepeat -> [ Call "lo_string_repeat" ]
    | Seq -> [ Call "lo_string_compare"; Eqz ]
    | Slt -> [ Call "lo_string_compare"; Instr.int 0; Lt_s ]
    | Sgt -> [ Call "lo_string_compare"; Instr.int 0; Gt_s ]

  let rec emit frame (e : T.Expr.t) : Instr.t list =
    match e.desc with
    | Lit (LInt n) -> [ Const n ]
    | Lit (LBool b) -> [ Instr.int (if b then 1 else 0) ]
    | Lit (LString "") -> [ Address Abi.empty_string ]
    | Lit (LString s) ->
        Literals.push (Frame.literals frame) s @ [ Instr.Call "lo_string_new" ]
    | Var (Local v) -> Frame.read frame v
    | Var (Field f) ->
        Frame.this frame @ [ Instr.Load (Abi.field_offset f.index) ]
    | Var (Global g) -> [ Address (Abi.global_symbol g) ]
    | This -> Frame.this frame
    | Null -> [ Instr.int 0 ]
    | New (target, actuals) -> Construct.emit ~expr:emit frame target actuals
    | MethodCall c -> Call.emit ~expr:emit frame c
    | Unary (Ineg, x) -> (Instr.int 0 :: emit frame x) @ [ Instr.Sub ]
    | Unary (Not, x) -> emit frame x @ [ Instr.Eqz ]
    | Unary (Srev, x) -> emit frame x @ [ Instr.Call "lo_string_reverse" ]
    (* & and | evaluate their right operand only when the left leaves the
       answer open. *)
    | Binary (And, l, r) ->
        emit frame l @ [ Instr.If (I32, emit frame r, [ Instr.int 0 ]) ]
    | Binary (Or, l, r) ->
        emit frame l @ [ Instr.If (I32, [ Instr.int 1 ], emit frame r) ]
    | Binary (op, l, r) ->
        Frame.with_temps frame (fun () ->
            let stores, loads =
              Operands.stage ~expr:emit frame [ Value l; Value r ]
            in
            stores @ loads @ binary op)
    | Cond (c, yes, no) ->
        emit frame c @ [ Instr.If (I32, emit frame yes, emit frame no) ]

  let call = Call.emit ~expr:emit

  let stage ?always frame operands =
    Operands.stage ?always ~expr:emit frame operands
end

(* Statements leave the operand stack as they found it. A function body is the
   outermost block; a return leaves it with the value on the stack, so the
   block's type is the function's result. *)
module Stmt = struct
  (* Labels are counted from the function's outermost block, index 0, which a
     return branches to; [depth] is how many enclose the current statement. *)
  type control = { depth : int; loop_exit : int option }

  let body = { depth = 1; loop_exit = None }
  let branch control index = [ Instr.Br (control.depth - 1 - index) ]
  let leave = branch body 0

  let rec emit frame control (s : T.Stmt.t) : Instr.t list =
    match s.desc with
    | Assign (Local v, e) -> Frame.write frame v (Expr.emit frame e)
    | Assign (Field f, e) ->
        (* The value is computed before `this` is loaded, since it may collect;
           nothing collects between the two, so a wasm local holds it whatever
           its type. Pointer stores go through the write barrier the ABI
           mandates. *)
        Frame.with_temps frame (fun () ->
            let value = Frame.hold frame ~pointer:false in
            let store =
              if Abi.is_pointer f.ty then
                Instr.int (Abi.field_offset f.index)
                :: Frame.unpark frame value
                @ [ Instr.Call "lo_gc_write_barrier" ]
              else
                Frame.unpark frame value
                @ [ Instr.Store (Abi.field_offset f.index) ]
            in
            Frame.park frame value (Expr.emit frame e)
            @ Frame.this frame @ store)
    | CallStmt c -> Expr.call frame c
    | If (c, yes, no) ->
        let inner = { control with depth = control.depth + 1 } in
        Expr.emit frame c
        @ [ Instr.If (Unit, block frame inner yes, block frame inner no) ]
    | While (c, body) ->
        (* The block is the loop's exit; inside, depth 0 repeats the loop and
           depth 1 leaves it. *)
        let inner =
          { depth = control.depth + 2; loop_exit = Some control.depth }
        in
        [
          Instr.Block
            ( Unit,
              [
                Loop
                  (Expr.emit frame c @ [ Instr.Eqz; Br_if 1 ]
                 @ block frame inner body @ [ Instr.Br 0 ]);
              ] );
        ]
    | Break -> (
        match control.loop_exit with
        | Some index -> branch control index
        | None -> invalid_arg "Stmt.emit: break outside a loop")
    | Return e -> Expr.emit frame e @ branch control 0
    | Skip -> []

  and block frame control (b : T.Stmt.block) =
    List.concat_map (emit frame control) (Liveoak_support.Nonempty.to_list b)

  let block frame b = block frame body b
  let stmts frame = List.concat_map (emit frame body)
end

(* A method is a function taking [this] first. *)
module Method = struct
  (* Output's methods branch on the receiver's stream field. *)
  let by_stream ~stderr ~stdout =
    [ Instr.Local_get 0; Load Abi.stream_offset; If (Unit, stderr, stdout) ]

  let intrinsic literals : T.Method.intrinsic -> Instr.t list =
    let write_stderr bytes =
      Literals.push literals bytes @ [ Instr.Call "host_write_stderr" ]
    in
    function
    | Read_int -> Instr.Call "lo_read_int" :: Stmt.leave
    | Read_bool -> Instr.Call "lo_read_bool" :: Stmt.leave
    | Read_string -> Instr.Call "lo_read_string" :: Stmt.leave
    | Eof -> Instr.Call "lo_eof" :: Stmt.leave
    | Print_int ->
        by_stream
          ~stderr:[ Local_get 1; Call "lo.stderr.int" ]
          ~stdout:[ Local_get 1; Call "lo_print_int" ]
    | Print_bool ->
        by_stream
          ~stderr:
            [
              Local_get 1; If (Unit, write_stderr "true", write_stderr "false");
            ]
          ~stdout:[ Local_get 1; Call "lo_print_bool" ]
    | Print_string ->
        by_stream
          ~stderr:
            [
              Local_get 1;
              Instr.int Abi.string_data_offset;
              Add;
              Local_get 1;
              Load Abi.string_length_offset;
              Call "host_write_stderr";
            ]
          ~stdout:[ Local_get 1; Call "lo_print_string" ]
    | Println ->
        by_stream ~stderr:(write_stderr "\n") ~stdout:[ Call "lo_println" ]

  let emit classes literals ~owner (m : T.Method.t) =
    let frame =
      Frame.create classes literals ~formals:m.formals ~locals:m.locals
    in
    let body =
      match m.body with
      | Source block -> Stmt.block frame block
      | Intrinsic i -> intrinsic literals i
    in
    Frame.define frame
      ~symbol:(Abi.method_symbol ~owner m.target.name)
      (Abi.signature_of m.target)
      body
end

(* A constructor is a function taking the freshly allocated [this] first and
   returning nothing; a delegation runs before its own body. *)
module Constructor = struct
  let emit classes literals ~owner (c : T.Constructor.t) =
    let frame =
      Frame.create classes literals ~formals:c.formals ~locals:c.locals
    in
    let delegate (d : T.Constructor.delegation) =
      (* `this` is pushed like a receiver: parked if an actual may collect. *)
      Frame.with_temps frame (fun () ->
          let self = Frame.hold frame ~pointer:true in
          let stores, loads =
            Expr.stage frame
              (Parked self :: List.map (fun e -> Operands.Value e) d.actuals)
          in
          Frame.park frame self (Frame.this frame)
          @ stores @ loads
          @ [
              Wasm.Instr.Call
                (Abi.constructor_symbol ~owner (List.length d.actuals));
            ])
    in
    let body =
      Option.fold ~none:[] ~some:delegate c.delegate @ Stmt.stmts frame c.body
    in
    Frame.define frame
      ~symbol:(Abi.constructor_symbol ~owner (List.length c.formals))
      { params = 1 + List.length c.formals; results = 0 }
      body
end

(* A class contributes its methods and constructors to the text section and its
   name, pointer offsets, vtable and descriptor to the data. *)
module Class = struct
  let declarations (c : T.Class.t) =
    List.map
      (fun (m : T.Method.t) ->
        Decl.Functype
          ( Abi.method_symbol ~owner:c.name m.target.name,
            Abi.signature_of m.target ))
      c.methods
    @ List.map
        (fun (k : T.Constructor.t) ->
          let arity = List.length k.formals in
          Decl.Functype
            ( Abi.constructor_symbol ~owner:c.name arity,
              { params = 1 + arity; results = 0 } ))
        c.constructors

  let functions classes literals (c : T.Class.t) =
    List.map (Method.emit classes literals ~owner:c.name) c.methods
    @ List.map (Constructor.emit classes literals ~owner:c.name) c.constructors

  let data (c : T.Class.t) =
    let pointer_offsets =
      List.filter_map
        (fun (f : T.Field.t) ->
          if Abi.is_pointer f.ty then Some (Abi.field_offset f.index) else None)
        c.fields
    in
    let vtable =
      List.map
        (fun (m : T.Method.t) -> Abi.method_symbol ~owner:c.name m.target.name)
        c.methods
    in
    let rodata symbol contents = { Data.symbol; section = Rodata; contents } in
    [
      rodata (Abi.name_symbol c.name) [ Ascii c.name; Byte 0 ];
      rodata
        (Abi.pointers_symbol c.name)
        (List.map (fun o -> Data.Int32 o) pointer_offsets);
      rodata (Abi.vtable_symbol c.name)
        (List.map (fun m -> Data.Address m) vtable);
      rodata (Abi.class_symbol c.name)
        [
          Address (Abi.name_symbol c.name);
          Int32 (String.length c.name);
          Int32 0;
          Int32 (Classes.instance_size c);
          Address (Abi.pointers_symbol c.name);
          Int32 (List.length pointer_offsets);
          Int32 (List.length vtable);
          Address (Abi.vtable_symbol c.name);
        ];
    ]
end

(* What the generated code assumes of its surroundings: the runtime entry
   points wasm-ld resolves against the archive, the host's stderr import, the
   linker's stack pointer, and the helpers that make LO's total integer
   division out of wasm's partial one. *)
module Runtime = struct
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
    @ List.map
        (fun (f : Func.t) -> Decl.Functype (f.symbol, f.signature))
        helpers
end

(* The pre-bound names: [in], [out] and [err] are static objects outside the
   collected heap, instances of the preamble classes. [err] reaches stderr
   through the host import, which takes bytes, so it brings its own integer
   formatter. *)
module Preamble = struct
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
        @ [
            Instr.If (Unit, [ Instr.int 0; Local_get 0; Sub; Local_set 2 ], []);
          ]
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

  let declarations =
    List.map (fun (f : Func.t) -> Decl.Functype (f.symbol, f.signature)) helpers

  let singleton symbol cls fields =
    {
      Data.symbol;
      section = Data;
      contents = Address (Abi.class_symbol cls) :: Int32 0 :: Int32 0 :: fields;
    }

  let data =
    [
      singleton (Abi.global_symbol In) "Input" [];
      singleton (Abi.global_symbol Out) "Output" [ Int32 0 ];
      singleton (Abi.global_symbol Err) "Output" [ Int32 1 ];
      {
        symbol = scratch;
        section = Data;
        contents = [ Bytes (String.make 12 '\000') ];
      };
    ]
end

(* The synthesized entry [lo_entry]: initialize the runtime, construct [Main]
   with its zero-argument constructor, and return what [main] returns. *)
module Entry = struct
  let signature : Signature.t = { params = 0; results = 1 }
  let declarations = [ Decl.Functype ("lo_entry", signature) ]

  (* Local 0 is the frame, whose one root is the Main object. *)
  let emit classes : Func.t =
    let size = Abi.frame_size 1 in
    let main = [ Instr.Local_get 0; Load (Abi.root_offset 0) ] in
    let empty_string (f : Liveoak_sema.Typed_ast.Field.t) =
      main
      @ [ Instr.Address Abi.empty_string; Store (Abi.field_offset f.index) ]
    in
    {
      symbol = "lo_entry";
      signature;
      locals = 1;
      body =
        [ Instr.Call "lo_runtime_init" ]
        @ [
            Instr.Global_get Abi.stack_pointer;
            Instr.int size;
            Sub;
            Local_tee 0;
            Global_set Abi.stack_pointer;
          ]
        @ [
            Instr.Local_get 0;
            Instr.int 1;
            Store 4;
            Local_get 0;
            Instr.int 0;
            Store (Abi.root_offset 0);
          ]
        @ [ Instr.Local_get 0; Call "lo_push_frame" ]
        @ [
            Instr.Local_get 0;
            Address (Abi.class_symbol "Main");
            Call "lo_alloc";
            Store (Abi.root_offset 0);
          ]
        @ List.concat_map empty_string (Classes.string_fields classes "Main")
        @ main
        @ [ Instr.Call (Abi.constructor_symbol ~owner:"Main" 0) ]
        @ main
        @ [ Instr.Call (Abi.method_symbol ~owner:"Main" "main") ]
        @ [
            Instr.Call "lo_pop_frame";
            Local_get 0;
            Instr.int size;
            Add;
            Global_set Abi.stack_pointer;
          ]
        @ [ Instr.Call "lo_runtime_shutdown" ];
    }
end

let assemble (Liveoak_sema.Typed_ast.Program classes) : Assembly.t =
  let table = Classes.of_program classes and literals = Literals.create () in
  (* Functions come before literal data: emitting them fills the pool. *)
  let functions =
    List.concat_map (Class.functions table literals) classes
    @ [ Entry.emit table ]
  in
  {
    declarations =
      Runtime.declarations @ Preamble.declarations @ Entry.declarations
      @ List.concat_map Class.declarations classes;
    functions = Runtime.helpers @ Preamble.helpers @ functions;
    data =
      List.concat_map Class.data classes
      @ Preamble.data @ Literals.data literals;
  }

let to_string program = Assembly.to_string (assemble program)
let write channel program = output_string channel (to_string program)
