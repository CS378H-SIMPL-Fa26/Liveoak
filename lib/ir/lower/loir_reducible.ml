module Cfg = Loir_cfg
module S = Cfg.Label_set

(* Tarjan's SCCs on a single-entry region. Cutting edges back to the region
   entry exposes nested loops which a top-level SCC decomposition would hide. *)
let components cfg members entry =
  let index = ref 0 in
  let indices = Hashtbl.create (S.cardinal members) in
  let low = Hashtbl.create (S.cardinal members) in
  let stack = Stack.create () in
  let active = ref S.empty in
  let result = ref [] in
  let rec visit label =
    let i = !index in
    incr index;
    Hashtbl.add indices label i;
    Hashtbl.add low label i;
    Stack.push label stack;
    active := S.add label !active;
    List.iter
      (fun (edge : Cfg.edge) ->
        let target = edge.target in
        if target <> entry && S.mem target members then
          if not (Hashtbl.mem indices target) then (
            visit target;
            Hashtbl.replace low label
              (min (Hashtbl.find low label) (Hashtbl.find low target)))
          else if S.mem target !active then
            Hashtbl.replace low label
              (min (Hashtbl.find low label) (Hashtbl.find indices target)))
      (Cfg.successors cfg label);
    if Hashtbl.find low label = i then
      let rec pop found =
        let next = Stack.pop stack in
        active := S.remove next !active;
        let found = S.add next found in
        if next = label then found else pop found
      in
      result := pop S.empty :: !result
  in
  (* Preserve CFG order rather than the order of hash-table iteration. *)
  List.iter
    (fun label ->
      if S.mem label members && not (Hashtbl.mem indices label) then visit label)
    (Cfg.labels cfg);
  List.rev !result

let find_multi_entry cfg =
  let ordered members =
    List.filter (fun label -> S.mem label members) (Cfg.labels cfg)
  in
  let rec region members entry =
    let rec search = function
      | [] -> None
      | component :: rest -> (
          let cyclic =
            S.cardinal component > 1
            || List.exists
                 (fun label ->
                   label <> entry
                   && List.exists
                        (fun (edge : Cfg.edge) -> edge.target = label)
                        (Cfg.successors cfg label))
                 (ordered component)
          in
          if not cyclic then search rest
          else
            let entries =
              List.filter
                (fun label ->
                  List.exists
                    (fun (edge : Cfg.edge) -> not (S.mem edge.source component))
                    (Cfg.predecessors cfg label))
                (ordered component)
            in
            match entries with
            | [] ->
                invalid_arg "Loir_reducible: reachable loop without an entry"
            | [ header ] -> (
                match region component header with
                | Some _ as found -> found
                | None -> search rest)
            | _ -> Some entries)
    in
    search (components cfg members entry)
  in
  region (Cfg.reachable cfg) (Cfg.entry cfg)

let func (original : Loir.Func.t) =
  match Cfg.build original with
  | Error errors -> Error errors
  | Ok initial_cfg ->
      let func =
        {
          original with
          blocks =
            List.filter
              (fun (block : Loir.Block.t) ->
                S.mem block.label (Cfg.reachable initial_cfg))
              original.blocks;
        }
      in
      let used =
        ref
          (S.of_list
             (List.map (fun (block : Loir.Block.t) -> block.label) func.blocks
             @ List.map fst (func.params @ func.locals @ func.temps)))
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
      let repair (func : Loir.Func.t) entries =
        let selector = fresh "$reloop" in
        let header = fresh ".L.reloop" in
        let tests = ref [] in
        let rec dispatch label i = function
          | [] -> assert false
          | [ target ] ->
              [
                {
                  Loir.Block.label;
                  hint = Some "irreducible dispatch";
                  instrs = [];
                  terminator = Br target;
                };
              ]
          | target :: rest ->
              let test = fresh "$reloop.test" in
              tests := (test, Loir.TBool) :: !tests;
              let next = fresh ".L.reloop" in
              {
                Loir.Block.label;
                hint = Some "irreducible dispatch";
                instrs =
                  [
                    Binary
                      {
                        dest = test;
                        op = Ieq;
                        lhs = Var selector;
                        rhs = Int (Int32.of_int i);
                      };
                  ];
                terminator =
                  Cbr { cond = Temp test; if_true = target; if_false = next };
              }
              :: dispatch next (i + 1) rest
        in
        let dispatchers = dispatch header 0 entries in
        let stubs = ref [] in
        let slots = List.mapi (fun i label -> (label, i)) entries in
        let blocks =
          List.map
            (fun (block : Loir.Block.t) ->
              let routed = ref [] in
              let target label =
                match List.assoc_opt label slots with
                | None -> label
                | Some slot -> (
                    match List.assoc_opt label !routed with
                    | Some stub -> stub
                    | None ->
                        (* Per-edge stubs keep outside predecessors outside the
                         new loop, even when both arms enter different entries. *)
                        let stub = fresh ".L.reloop.edge" in
                        routed := (label, stub) :: !routed;
                        stubs :=
                          {
                            Loir.Block.label = stub;
                            hint = Some "irreducible edge";
                            instrs =
                              [
                                Copy
                                  {
                                    dest = selector;
                                    src = Int (Int32.of_int slot);
                                  };
                              ];
                            terminator = Br header;
                          }
                          :: !stubs;
                        stub)
              in
              let terminator =
                match block.terminator with
                | Loir.Terminator.Br label -> Loir.Terminator.Br (target label)
                | Cbr { cond; if_true; if_false } ->
                    (* Explicit sequencing keeps generated names deterministic. *)
                    let if_true = target if_true in
                    let if_false = target if_false in
                    Cbr { cond; if_true; if_false }
                | Suspend { value; resume; receive } ->
                    Suspend { value; resume = target resume; receive }
                | Switch { value; cases; default } ->
                    let cases = List.map target cases in
                    let default = target default in
                    Switch { value; cases; default }
                | (Ret _ | Abort _) as terminal -> terminal
              in
              { block with terminator })
            func.blocks
        in
        {
          func with
          locals = func.locals @ [ (selector, TInt) ];
          temps = func.temps @ List.rev !tests;
          blocks = blocks @ dispatchers @ List.rev !stubs;
        }
      in
      let rec lower func =
        match Cfg.build func with
        | Error errors -> Error errors
        | Ok cfg -> (
            match find_multi_entry cfg with
            | None -> Ok func
            | Some entries -> lower (repair func entries))
      in
      lower func
