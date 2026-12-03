let func (f : Loir.Func.t) =
  match (f.source, f.blocks) with
  | None, _ | _, [] -> f
  | Some source, (entry : Loir.Block.t) :: rest ->
      let named = List.map (fun (v : Loir.Source.var) -> v.name) source.vars in
      let entry =
        { entry with instrs = Loir.Instr.Keep_alive named :: entry.instrs }
      in
      { f with blocks = entry :: rest }

let pass : (Loir.t, Loir.t) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"keep-named"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:Loir_print.pp
    ~pp_in:Loir_print.pp (fun (p : Loir.t) ->
      { p with functions = List.map func p.functions })
