let func (f : Loir.Func.t) =
  match f.source with
  | None -> f
  | Some source ->
      let named = List.map (fun (v : Loir.Source.var) -> v.name) source.vars in
      let block (b : Loir.Block.t) =
        match b.terminator with
        | Ret _ | Abort _ | Suspend _ ->
            { b with instrs = b.instrs @ [ Loir.Instr.Keep_alive named ] }
        | Br _ | Cbr _ | Switch _ -> b
      in
      { f with blocks = List.map block f.blocks }

let pass : (Loir.t, Loir.t) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"keep-named"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:Loir_print.pp
    ~pp_in:Loir_print.pp (fun (p : Loir.t) ->
      { p with functions = List.map func p.functions })
