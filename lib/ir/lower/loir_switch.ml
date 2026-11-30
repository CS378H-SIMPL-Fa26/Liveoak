open Loir
module S = Set.Make (String)

let func (f : Func.t) =
  let used =
    ref
      (S.of_list
         (List.map (fun (block : Block.t) -> block.label) f.blocks
         @ List.map fst (f.params @ f.locals @ f.temps)))
  in
  let next = ref 0 in
  let rec fresh prefix =
    let name = prefix ^ "." ^ string_of_int !next in
    incr next;
    if S.mem name !used then fresh prefix
    else (
      used := S.add name !used;
      name)
  in
  let locals = ref [] and temps = ref [] in
  (* [label] ends with [instrs] and the first test; each later test gets a
     block of its own, and the last falls through to [default]. *)
  let rec chain (block : Block.t) instrs selector tests default =
    match tests with
    | [] -> [ { block with instrs; terminator = Terminator.Br default } ]
    | (index, target) :: rest ->
        let test = fresh "$switch.test" in
        temps := (test, TBool) :: !temps;
        let if_false =
          match rest with [] -> default | _ :: _ -> fresh ".L.switch"
        in
        {
          block with
          instrs =
            instrs
            @ [
                Instr.Binary
                  {
                    dest = test;
                    op = Ieq;
                    lhs = Var selector;
                    rhs = Int (Int32.of_int index);
                  };
              ];
          terminator = Cbr { cond = Temp test; if_true = target; if_false };
        }
        ::
        (match rest with
        | [] -> []
        | _ :: _ ->
            chain
              {
                Block.label = if_false;
                hint = Some "switch";
                instrs = [];
                terminator = Br default;
              }
              [] selector rest default)
  in
  let blocks =
    List.concat_map
      (fun (block : Block.t) ->
        match block.terminator with
        | Switch { value; cases; default } ->
            let selector = fresh "$switch" in
            locals := (selector, TInt) :: !locals;
            let tests =
              List.filter
                (fun (_, target) -> target <> default)
                (List.mapi (fun index target -> (index, target)) cases)
            in
            chain block
              (block.instrs @ [ Instr.Copy { dest = selector; src = value } ])
              selector tests default
        | Br _ | Cbr _ | Ret _ | Abort _ | Suspend _ -> [ block ])
      f.blocks
  in
  {
    f with
    locals = f.locals @ List.rev !locals;
    temps = f.temps @ List.rev !temps;
    blocks;
  }
