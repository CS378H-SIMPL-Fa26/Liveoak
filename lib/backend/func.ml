(* A function around its body: the frame is registered on entry and released
   after the body's block, which every return branches to. Pointer formals
   are copied into their roots and never read from their parameters again. *)

open Asm

let define (env : Env.t) ~symbol ~params ~results ~locals body =
  let roots = Env.roots env in
  let size = Abi.frame_size roots in
  let init root =
    let value =
      match List.find_opt (fun (_, r) -> r = root) env.roots with
      | Some (slot, _) when slot < env.formals -> local_get (slot + 1)
      | Some _ -> const "0"
      | None -> if root = 0 then local_get 0 else const "0"
    in
    local_get env.fp ^ value ^ store (Abi.root_offset root)
  in
  let prologue =
    instruction "global.get __stack_pointer"
    ^ int size ^ instruction "i32.sub"
    ^ instruction ("local.tee " ^ Int.to_string env.fp)
    ^ instruction "global.set __stack_pointer"
    ^ local_get env.fp ^ int roots ^ store 4
    ^ String.concat "" (List.init roots init)
    ^ local_get env.fp ^ call "lo_push_frame"
  in
  let epilogue =
    call "lo_pop_frame" ^ local_get env.fp ^ int size ^ instruction "i32.add"
    ^ instruction "global.set __stack_pointer"
  in
  function_block symbol ~params ~results
    (instruction (".local " ^ i32s (locals + 1 + Env.scalar_temps env))
    ^ prologue
    ^ instruction (if results = 0 then "block" else "block i32")
    ^ body
    ^ (if results = 0 then "" else instruction "unreachable")
    ^ instruction "end_block" ^ epilogue ^ instruction "end_function")
