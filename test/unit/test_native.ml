module N = Liveoak_backend.Native
module L = Liveoak_ir.Loir

let check condition message = if not condition then failwith message

let contains text fragment =
  let rec search i =
    i + String.length fragment <= String.length text
    && (String.sub text i (String.length fragment) = fragment || search (i + 1))
  in
  search 0

let block label instrs terminator : L.Block.t =
  { label; hint = None; instrs; terminator }

let func : L.Func.t =
  {
    name = "demo";
    params = [ ("x", L.TInt) ];
    locals = [];
    temps = [ ("result", L.TInt) ];
    ret = L.TInt;
    line = Liveoak_support.Loc.dummy;
    named = [];
    blocks =
      [
        block "entry"
          [
            L.Instr.Call { dest = None; callee = "effect"; args = [] };
            L.Instr.Unary
              {
                dest = "result";
                op = L.Instr.Ineg;
                operand = L.Operand.Var "x";
              };
          ]
          (L.Terminator.Ret (Some (L.Operand.Temp "result")));
        block "dead"
          [
            L.Instr.Nullcheck
              { ptr = L.Operand.Null; method_name = "dead_method" };
          ]
          (L.Terminator.Ret (Some (L.Operand.Int 0l)));
      ];
  }

let program functions : L.t =
  { classes = []; literals = []; debug = None; functions }

let assembly = function
  | Ok text -> text
  | Error error -> failwith (Format.asprintf "%a" N.pp_error error)

let () =
  let text = assembly (N.program (program [ func ])) in
  (* [-x], returned: x arrives in edi and crosses the call in a callee-saved
     register; the negation's result, which crosses nothing, takes a
     caller-saved one, which the two-address fixup copies x into. With no roots
     there is no shadow frame, and the result goes straight to eax. *)
  check
    (contains text "mov rbx, rdi")
    "default compiler did not allocate registers";
  check (contains text "mov ecx, ebx\n  neg ecx") "two-address fixup missing";
  check
    (contains text "QWORD PTR [rbp-8], rbx")
    "callee-saved register not saved";
  check (contains text "mov eax, ecx") "result not returned in eax";
  check (not (contains text "lo_push_frame")) "rootless function pushed a frame";
  check (not (contains text "_dead:")) "original unreachable block emitted";
  check
    (not (contains text ".Llo_method_name_0:"))
    "method pool used unpruned function";
  let baseline prepared =
    N.Allocation.spill_everything (N.Prepared_function.func prepared)
  in
  let spilled = assembly (N.program ~allocate:baseline (program [ func ])) in
  check
    (not (contains spilled "_dead:"))
    "custom allocator did not receive the pruned function";
  check
    (not (contains spilled "mov rbx, rdi"))
    "spill baseline allocated registers";
  check (contains spilled "neg r10d") "spilled negation not through scratch";
  match N.program (program [ { func with blocks = [] } ]) with
  | Error
      ({ function_name = "demo"; cause = N.Prepared_function.Cfg_errors _ } as
       error) ->
      check
        (contains (Format.asprintf "%a" N.pp_error error) "demo")
        "diagnostic omitted function"
  | _ -> failwith "preparation failure not propagated"
