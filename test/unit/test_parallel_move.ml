(* Parallel moves, checked by running the emitted movs on a register file:
   every destination ends holding its source's value from before the moves. *)
module N = Liveoak_backend.Native
module R = N.Register
module P = N.Parallel_move

let check condition message = if not condition then failwith message

let all =
  R.[ Rax; Rcx; Rdx; Rbx; Rsi; Rdi; R8; R9; R10; R11; R12; R13; R14; R15 ]

let register_named name =
  List.find_opt (fun r -> R.name R.W64 r = name || R.name R.W32 r = name) all

(* Each register starts holding its own name; an immediate is its digits. *)
let run moves =
  let b = Buffer.create 64 in
  P.emit b ~scratch:R.Rax moves;
  let file = Hashtbl.create 16 in
  List.iter (fun r -> Hashtbl.replace file r (R.name R.W64 r)) all;
  String.split_on_char '\n' (Buffer.contents b)
  |> List.iter (fun line ->
      match String.split_on_char ' ' (String.trim line) with
      | [ "mov"; dst; src ] -> (
          let dst = String.sub dst 0 (String.length dst - 1) in
          match (register_named dst, register_named src) with
          | Some dst, Some src ->
              Hashtbl.replace file dst (Hashtbl.find file src)
          | Some dst, None -> Hashtbl.replace file dst src
          | None, _ -> failwith ("unexpected destination " ^ dst))
      | [ "" ] -> ()
      | _ -> failwith ("unexpected instruction " ^ line));
  fun r -> Hashtbl.find file r

let move dst src = { P.dst; src = P.Register src; width = R.W64 }

let expect moves =
  let after = run moves in
  List.iter
    (fun (m : P.move) ->
      let expected =
        match m.src with
        | Register src -> R.name R.W64 src
        | Immediate n -> Int64.to_string n
        | Memory _ | Address _ -> failwith "unsimulated source"
      in
      check (after m.dst = expected) ("wrong value in " ^ R.name R.W64 m.dst))
    moves

let () =
  (* A swap and a three-cycle, through the scratch register. *)
  expect R.[ move Rdi Rsi; move Rsi Rdi ];
  expect R.[ move Rdi Rsi; move Rsi Rdx; move Rdx Rdi ];
  (* A chain must run from its far end; a self-move does nothing. *)
  let chain = R.[ move Rdi Rbx; move Rsi Rdi; move Rdx Rsi; move Rcx Rcx ] in
  expect chain;
  check (run chain R.Rbx = "rbx") "a source was clobbered";
  (* An immediate whose destination another move reads waits for it. *)
  expect
    [
      { P.dst = R.Rsi; src = P.Immediate 7L; width = R.W32 };
      move R.Rdi R.Rsi;
      move R.Rdx R.Rcx;
      move R.Rcx R.Rdx;
    ]
