open Liveoak_support
open Liveoak_frontend

type var_kind = Formal of int | Local of int
type binding = { kind : var_kind; ty : Ast.ty; loc : Loc.t }
type func_sig = { formals : Ast.ty list; ret : Ast.ty; floc : Loc.t }

module SMap = Map.Make (String)

type scope = binding SMap.t
type body_key = string

let key_of_method (m : Ast.method_decl) : body_key = m.mname

(* Insertion order is kept beside the maps so dumps follow source order. *)
type t = {
  funcs : func_sig SMap.t;
  func_order : string list; (* reversed *)
  bodies : scope SMap.t;
  body_order : body_key list; (* reversed *)
}

let empty : t =
  { funcs = SMap.empty; func_order = []; bodies = SMap.empty; body_order = [] }

let add_func (st : t) (name : string) (sg : func_sig) : t =
  {
    st with
    funcs = SMap.add name sg st.funcs;
    func_order = name :: st.func_order;
  }

let add_body (st : t) (key : body_key) (sc : scope) : t =
  {
    st with
    bodies = SMap.add key sc st.bodies;
    body_order = key :: st.body_order;
  }

let lookup_func (st : t) (name : string) : func_sig option =
  SMap.find_opt name st.funcs

let scope_of (st : t) (key : body_key) : scope = SMap.find key st.bodies
let empty_scope : scope = SMap.empty
let bind (sc : scope) (name : string) (b : binding) : scope = SMap.add name b sc

let lookup_var (sc : scope) (name : string) : binding option =
  SMap.find_opt name sc

let dump_binding (ppf : Format.formatter) ((name, b) : string * binding) : unit
    =
  match b.kind with
  | Formal i ->
      Format.fprintf ppf "(formal %d %s %s)" i name
        (Ast_printer.string_of_ty b.ty)
  | Local i ->
      Format.fprintf ppf "(local %d %s %s)" i name
        (Ast_printer.string_of_ty b.ty)

(* Bindings print in slot order, formals before locals. *)
let dump_scope (ppf : Format.formatter) ((key, sc) : body_key * scope) : unit =
  let rank (_, (b : binding)) =
    match b.kind with Formal i -> (0, i) | Local i -> (1, i)
  in
  let bs =
    List.sort (fun a b -> compare (rank a) (rank b)) (SMap.bindings sc)
  in
  Format.fprintf ppf "@[<hv 2>(scope %s" key;
  List.iter (fun b -> Format.fprintf ppf "@ %a" dump_binding b) bs;
  Format.fprintf ppf ")@]"

let dump_func (ppf : Format.formatter) ((name, sg) : string * func_sig) : unit =
  Format.fprintf ppf "@[<h>(function %s (" name;
  Format.pp_print_list
    ~pp_sep:(fun ppf () -> Format.pp_print_string ppf " ")
    (fun ppf ty -> Format.pp_print_string ppf (Ast_printer.string_of_ty ty))
    ppf sg.formals;
  Format.fprintf ppf ") %s)@]" (Ast_printer.string_of_ty sg.ret)

let dump (ppf : Format.formatter) (st : t) : unit =
  Format.fprintf ppf "@[<v 2>(symtab@ @[<v 2>(functions";
  List.iter
    (fun name ->
      Format.fprintf ppf "@ %a" dump_func (name, SMap.find name st.funcs))
    (List.rev st.func_order);
  Format.fprintf ppf ")@]@ @[<v 2>(scopes";
  List.iter
    (fun key ->
      Format.fprintf ppf "@ %a" dump_scope (key, SMap.find key st.bodies))
    (List.rev st.body_order);
  Format.fprintf ppf ")@])@]"
