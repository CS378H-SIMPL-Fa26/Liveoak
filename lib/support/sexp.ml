type box =
  | H  (** never breaks *)
  | Hv  (** one line if it fits, else one item per line *)
  | V  (** one item per line *)

type t =
  | Atom of string
  | List of box * t list  (** [(item item ...)] *)
  | Seq of box * t list  (** [item item ...], no parentheses *)

(* [(head item ...)]: the head words stay on one line; only the items break. *)
let list ?(box = Hv) (head : string list) (items : t list) : t =
  List (box, Seq (H, List.map (fun w -> Atom w) head) :: items)

let open_box (ppf : Format.formatter) : box -> unit = function
  | H -> Format.pp_open_hbox ppf ()
  | Hv -> Format.pp_open_hvbox ppf 2
  | V -> Format.pp_open_vbox ppf 2

let rec pp (ppf : Format.formatter) : t -> unit = function
  | Atom s -> Format.pp_print_string ppf s
  | List (box, items) ->
      open_box ppf box;
      Format.pp_print_string ppf "(";
      pp_items ppf items;
      Format.pp_print_string ppf ")";
      Format.pp_close_box ppf ()
  | Seq (box, items) ->
      open_box ppf box;
      pp_items ppf items;
      Format.pp_close_box ppf ()

and pp_items (ppf : Format.formatter) : t list -> unit = function
  | [] -> ()
  | item :: rest ->
      pp ppf item;
      List.iter
        (fun item ->
          Format.pp_print_space ppf ();
          pp ppf item)
        rest
