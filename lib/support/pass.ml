(* Passes are applied explicitly in the driver
   with [apply], which also handles --dump-after / --stop-after. *)

type dump = No_dump | All | Only of string Nonempty.t

type ctx = {
  dump : dump;
  dump_on_error : bool; (* dump a failing pass's INPUT to stderr *)
  stop_after : string option;
  ppf : Format.formatter;
      (* where successful-pass dumps go. Dumps are diagnostics, so they default
         to stderr; stdout is reserved for the compilation artifact. *)
}

let default_ctx : ctx =
  {
    dump = No_dump;
    dump_on_error = false;
    stop_after = None;
    ppf = Format.err_formatter;
  }

type ('a, 'b) t = {
  name : string;
  sentinel : Error_code.t;
  pp : (Format.formatter -> 'b -> unit) option; (* printer for the OUTPUT *)
  pp_in : (Format.formatter -> 'a -> unit) option; (* printer for the INPUT *)
  run : 'a -> 'b; (* raises Diag.Error on failure *)
}

exception Stop
(* Raised by [apply] when --stop-after fires. *)

let make :
    name:string ->
    sentinel:Error_code.t ->
    ?pp:(Format.formatter -> 'b -> unit) ->
    ?pp_in:(Format.formatter -> 'a -> unit) ->
    ('a -> 'b) ->
    ('a, 'b) t =
 fun ~name ~sentinel ?pp ?pp_in run -> { name; sentinel; pp; pp_in; run }

let should_dump (dump : dump) (name : string) : bool =
  match dump with
  | No_dump -> false
  | All -> true
  | Only names -> List.mem name (Nonempty.to_list names)

let apply (ctx : ctx) (pass : ('a, 'b) t) (x : 'a) : 'b =
  let y =
    match pass.run x with
    | y -> y
    | exception e -> (
        (* The contents a pass just choked on is exactly what we want to see. *)
        (if ctx.dump_on_error then
           match pass.pp_in with
           | Some pp ->
               Format.eprintf "=== input of failed pass %s ===@.%a@." pass.name
                 pp x
           | None ->
               Format.eprintf "pass %s failed; its input has no printer@."
                 pass.name);
        match e with
        | Diag.Error _ -> raise e
        | e ->
            Diag.errorf ~code:pass.sentinel "pass %s crashed: %s" pass.name
              (Printexc.to_string e))
  in
  (if should_dump ctx.dump pass.name then
     match pass.pp with
     | Some pp -> Format.fprintf ctx.ppf "=== after %s ===@.%a@." pass.name pp y
     | None ->
         Format.eprintf "warning: pass %s has no printer, nothing to dump@."
           pass.name);
  (match ctx.stop_after with
  | Some name when String.equal name pass.name -> raise Stop
  | _ -> ());
  y
