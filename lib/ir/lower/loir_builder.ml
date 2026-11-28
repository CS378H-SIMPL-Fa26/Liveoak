open Liveoak_frontend
open Loir

(* Source types as the IR sees them. *)
let lower_ty : Ty.t -> ty = function
  | Ty.Int -> TInt
  | Ty.Bool -> TBool
  | Ty.String | Ty.Class _ | Ty.Null | Ty.Gen _ -> TPtr
  | Ty.Void -> TVoid

let source_ty : Ty.t -> Source.ty = function
  | Ty.Int -> Int
  | Ty.Bool -> Bool
  | Ty.String -> Ref "String"
  | Ty.Class name -> Ref name
  | Ty.Gen _ -> Generator
  | Ty.Null | Ty.Void ->
      invalid_arg "source_ty: nothing is declared null or void"

(* The names below are internal: they identify the temporaries, join variables
   and blocks of one function, and nothing outside it reads them. The linkage
   names the backend and the runtime agree on are in [Symbols]. [$] cannot
   appear in a LiveOak identifier, so a join variable never collides with one
   from the source. *)
let temp_name index = "t" ^ string_of_int index
let local_name index = "$join" ^ string_of_int index
let block_label index = ".L" ^ string_of_int index

type block_ref = { label : label; hint : string }
type open_block = { block : block_ref; instrs_rev : Instr.t list }

type t = {
  layout : Layout.t;
  name : symbol;
  next_temp : int;
  next_local : int;
  next_label : int;
  temps_rev : (temp * ty) list;
  locals_rev : (var * ty) list;
  blocks_rev : Block.t list;
  current : open_block option;
}

let create ?entry_label layout ~name =
  {
    layout;
    name;
    next_temp = 0;
    next_local = 0;
    next_label = 0;
    temps_rev = [];
    locals_rev = [];
    blocks_rev = [];
    current =
      Some
        {
          block =
            { label = Option.value entry_label ~default:name; hint = "entry" };
          instrs_rev = [];
        };
  }

let layout builder = builder.layout
let is_open builder = Option.is_some builder.current

let fresh_temp builder ty =
  let temp = temp_name builder.next_temp in
  ( {
      builder with
      next_temp = builder.next_temp + 1;
      temps_rev = (temp, ty) :: builder.temps_rev;
    },
    temp )

let fresh_local builder ty =
  let local = local_name builder.next_local in
  ( {
      builder with
      next_local = builder.next_local + 1;
      locals_rev = (local, ty) :: builder.locals_rev;
    },
    local )

let fresh_block builder hint =
  ( { builder with next_label = builder.next_label + 1 },
    { label = block_label builder.next_label; hint } )

let start_block builder block =
  match builder.current with
  | Some _ -> Error Lower_error.Block_overlap
  | None -> Ok { builder with current = Some { block; instrs_rev = [] } }

let emit builder instr =
  match builder.current with
  | None -> Error Lower_error.Emit_after_terminator
  | Some open_ ->
      Ok
        {
          builder with
          current = Some { open_ with instrs_rev = instr :: open_.instrs_rev };
        }

let terminate builder terminator =
  match builder.current with
  | None -> Error Lower_error.Terminate_closed_block
  | Some { block; instrs_rev } ->
      let finished : Block.t =
        {
          label = block.label;
          hint = Some block.hint;
          instrs = List.rev instrs_rev;
          terminator;
        }
      in
      Ok
        {
          builder with
          blocks_rev = finished :: builder.blocks_rev;
          current = None;
        }

let finish builder ~params ~locals ~ret ~source ~generator =
  match builder.current with
  | Some _ -> Error Lower_error.Unfinished_block
  | None ->
      let func : Func.t =
        {
          name = builder.name;
          params;
          locals = locals @ List.rev builder.locals_rev;
          temps = List.rev builder.temps_rev;
          ret;
          blocks = List.rev builder.blocks_rev;
          source;
          generator;
        }
      in
      Ok func

let fresh_blocks builder first second third =
  let builder, first = fresh_block builder first in
  let builder, second = fresh_block builder second in
  let builder, third = fresh_block builder third in
  (builder, first, second, third)
