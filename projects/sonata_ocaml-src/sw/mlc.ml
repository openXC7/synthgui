(* mlc.ml: the mini-ML compiler of the bytecode project (io/comp.ml), on the Sonata board, typed with the joystick.

   A phrase typed on the on-screen keyboard is compiled, when RETURN is pressed, to bytecode beside the compiler's own
   code in the processor's code RAM (ocaml_sonata.sv with CODE_RAM), run there, and its type and value shown:

     # let rec fact n = if n = 0 then 1 else n * fact (n - 1)
     val fact : int -> int = <fun>
     # fact 10
     - : int = 3628800

   This is comp.ml with its network (DHCP, ARP, ICMP, UDP, TCP, NFS), RAM disk, channels and image building taken
   out, the UART replaced by a terminal on the LCD, and the keyboard and its loop as the main program.  The compiler
   itself is unchanged: its parser, type inference, pattern matching and code generator, the floats on the FPU.  It
   does not compile itself here; that needs the VC707's memory. *)

external ( = ) : 'a -> 'a -> bool = "%equal"
external ( <> ) : 'a -> 'a -> bool = "%notequal"
external ( < ) : 'a -> 'a -> bool = "%lessthan"
external ( > ) : 'a -> 'a -> bool = "%greaterthan"
external ( <= ) : 'a -> 'a -> bool = "%lessequal"
external ( >= ) : 'a -> 'a -> bool = "%greaterequal"
external ( + ) : int -> int -> int = "%addint"
external ( - ) : int -> int -> int = "%subint"
external ( * ) : int -> int -> int = "%mulint"
external ( / ) : int -> int -> int = "%divint"
external ( mod ) : int -> int -> int = "%modint"
external ( ~- ) : int -> int = "%negint"
external ( land ) : int -> int -> int = "%andint"
external ( lor ) : int -> int -> int = "%orint"
external ( lxor ) : int -> int -> int = "%xorint"
external ( lsl ) : int -> int -> int = "%lslint"
external ( lsr ) : int -> int -> int = "%lsrint"
external ( && ) : bool -> bool -> bool = "%sequand"
external ( || ) : bool -> bool -> bool = "%sequor"
external not : bool -> bool = "%boolnot"
external int_of_char : char -> int = "%identity"
external char_of_int : int -> char = "%identity"
external magic : 'a -> 'b = "%identity"
external raise : exn -> 'a = "%raise"
external string_length : string -> int = "%string_length"
external string_get : string -> int -> char = "%string_safe_get"
external string_equal : string -> string -> bool = "caml_string_equal"
external create_bytes : int -> bytes = "caml_create_bytes"
external bytes_set : bytes -> int -> char -> unit = "%bytes_unsafe_set"
external bytes_get : bytes -> int -> char = "%bytes_unsafe_get"
external bytes_to_string : bytes -> string = "%bytes_to_string"
external array_get : 'a array -> int -> 'a = "%array_safe_get"
external array_set : 'a array -> int -> 'a -> unit = "%array_safe_set"

type 'a ref = { mutable contents : 'a }
external ref : 'a -> 'a ref = "%makemutable"
external ( ! ) : 'a ref -> 'a = "%field0"
external ( := ) : 'a ref -> 'a -> unit = "%setfield0"

(* ==== HW: the Sonata design's I/O space (ocaml_sonata.sv) ==== *)
external io_read : int -> int = "vm_io_read"
external io_write : int -> int -> unit = "vm_io_write"
external make_vect : int -> 'a -> 'a array = "caml_make_vect"

let leds = 0
let timer_ms = 2
let now () = io_read timer_ms
let joystick () = io_read 1
let frames () = io_read 3
let wait_frame () = let f = frames () in while frames () = f do () done
let colour c = io_write 5 c
let paper c = io_write 6 c
let rect x y w h c = colour c; io_write 8 (x lor (y lsl 8)); io_write 9 (w lor (h lsl 8))
let at x y = io_write 10 (x lor (y lsl 8))
let draw_char c = io_write 11 c
let rgb r g b = ((r lsr 3) lsl 11) lor ((g lsr 2) lsl 5) lor (b lsr 3)
(* 0 black, 1 navy, 2 white, 3 grey, 4 yellow, 5 orange, 6 green, 7 cyan *)
let set_palette () =
  io_write 16 (rgb 0 0 0); io_write 17 (rgb 20 28 60); io_write 18 (rgb 240 240 232); io_write 19 (rgb 120 124 140);
  io_write 20 (rgb 250 210 60); io_write 21 (rgb 240 130 40); io_write 22 (rgb 90 200 90); io_write 23 (rgb 80 200 230)
(* ==== END HW ==== *)

(* ---- the terminal: the top t_rows lines of the LCD, 20 columns of the 8x8 font ----
   What is on it is kept, so that it can scroll; a line that fills moves on at once. *)
let t_cols = 20
let t_rows = 9
let scr = create_bytes (20 * 9)
let scrc = create_bytes (20 * 9)
let crow = ref 0
let ccol = ref 0
let fg = ref 2
let scr_get i = int_of_char (bytes_get scr i)
let show_cursor on = rect (8 * !ccol) (8 * !crow + 7) 8 1 (if on then 4 else 0)

let redraw_text () =
  rect 0 0 160 72 0; paper 16;
  for r = 0 to t_rows - 1 do
    for c = 0 to t_cols - 1 do
      let ch = scr_get (r * 20 + c) in
      if ch <> 32 then begin
        at (8 * c) (8 * r); colour (int_of_char (bytes_get scrc (r * 20 + c))); draw_char ch
      end
    done
  done

let t_newline () =
  ccol := 0;
  if !crow = t_rows - 1 then begin
    for i = 0 to 20 * 8 - 1 do bytes_set scr i (bytes_get scr (i + 20)); bytes_set scrc i (bytes_get scrc (i + 20)) done;
    for i = 20 * 8 to 20 * 9 - 1 do bytes_set scr i ' ' done;
    redraw_text ()
  end else crow := !crow + 1

let tput ch =
  if ch = 10 then t_newline ()
  else if ch = 13 then ()
  else begin
    let ch = if ch < 32 || ch > 126 then 63 else ch in
    bytes_set scr (!crow * 20 + !ccol) (char_of_int ch); bytes_set scrc (!crow * 20 + !ccol) (char_of_int !fg);
    at (8 * !ccol) (8 * !crow); colour !fg; paper 0; draw_char ch;
    ccol := !ccol + 1;
    if !ccol = t_cols then t_newline ()
  end

let t_clear () =
  for i = 0 to 20 * 9 - 1 do bytes_set scr i ' ' done;
  crow := 0; ccol := 0; rect 0 0 160 72 0

(* ---- output: to the terminal ---- *)
let putc c = tput (int_of_char c)
let puts s = for i = 0 to string_length s - 1 do putc (string_get s i) done
let newline () = putc '\n'
let rec put_nat n =
  if n >= 10 then put_nat (n / 10);
  putc (char_of_int (48 + n mod 10))
let put_int n = if n < 0 then begin putc '-'; put_nat (- n) end else put_nat n
let uart_putc c = putc c
let uart_puts s = puts s
let uart_dec n = put_nat n

(* ---- the line being evaluated (the tokenizer reads it) ---- *)
let line_max = 1000
let line = ref (create_bytes line_max)
let line_len = ref 0

(* ---- floating point ----
   The processor does these in hardware (fpga/fpu-rtl); here they are just
   the externals, since this file compiles without the standard library. *)
external ( +. ) : float -> float -> float = "caml_add_float" "%addfloat"
external ( -. ) : float -> float -> float = "caml_sub_float" "%subfloat"
external ( *. ) : float -> float -> float = "caml_mul_float" "%mulfloat"
external ( /. ) : float -> float -> float = "caml_div_float" "%divfloat"
external ( ~-. ) : float -> float = "caml_neg_float" "%negfloat"
external float_of_int : int -> float = "caml_float_of_int" "%floatofint"
external int_of_float : float -> int = "caml_int_of_float" "%intoffloat"
external flt_lt : float -> float -> bool = "caml_lt_float" "%lessthan"
external flt_le : float -> float -> bool = "caml_le_float" "%lessequal"
external flt_eq : float -> float -> bool = "caml_eq_float" "%equal"

(* ---- the transcendental functions ----
   Built on what the FPU answers -- add, multiply, divide, square root and
   the comparisons -- by range reduction and a series, and kept identical
   to io/trig.ml, whose accuracy io/test/trig measures against libm: a few
   parts in 1e16 for sine, cosine, exponential and logarithm. *)
external sqrt : float -> float = "caml_sqrt_float" "%sqrtfloat"
external abs_float : float -> float = "caml_abs_float" "%absfloat"
let ( <. ) (a : float) (b : float) = flt_lt a b
let ( <=. ) (a : float) (b : float) = flt_le a b
let ( =. ) (a : float) (b : float) = flt_eq a b


(* ---- tokens ---- *)
type token = TInt of int | TFloat of float | TId of string | TSym of string
            | TStr of string

let is_digit c = c >= 48 && c <= 57
let is_hex c = (c >= 48 && c <= 57) || (c >= 97 && c <= 102) || (c >= 65 && c <= 70)
let hex_val c = if c <= 57 then c - 48 else if c >= 97 then c - 87 else c - 55
let is_alpha c = (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c = 95
let is_space c = c = 32 || c = 9
let char_at i = int_of_char (bytes_get !line i)

let substring from upto =
  let b = create_bytes (upto - from) in
  for i = from to upto - 1 do bytes_set b (i - from) (bytes_get !line i) done;
  bytes_to_string b

(* two-character operators first, then one *)
(* An operator is a run of operator characters, as in OCaml: <=. and ^^ and :=
   are each one token, and a user may define any of them.  A lone . is field
   selection, so a point cannot start one; ( ) , [ ] ; { } stand alone. *)
let is_opchar c =
  c = 33 || c = 36 || c = 37 || c = 38 || c = 42 || c = 43 || c = 45 || c = 46 || c = 47
  || c = 58 || c = 60 || c = 61 || c = 62 || c = 63 || c = 64 || c = 94 || c = 124 || c = 126

let symbol_len i =
  let c = char_at i in
  if is_opchar c && c <> 46 then begin
    let j = ref (i + 1) in
    while !j < !line_len && is_opchar (char_at !j) do j := !j + 1 done;
    !j - i
  end
  else if c = 40 || c = 41 || c = 44 || c = 91 || c = 93 || c = 59 || c = 123 || c = 125 || c = 46 then 1
  else 0

type 'a result = Ok of 'a | Err of string

let tokenize () =
  let rec go i acc =
    if i >= !line_len then Ok (rev acc [])
    else begin
      let c = char_at i in
      if is_space c then go (i + 1) acc
      else if c = 59 && i + 1 < !line_len && char_at (i + 1) = 59 then go (i + 2) acc      (* ;; ends a phrase: here it is nothing *)
      (* 0x1F: hexadecimal *)
      else if c = 48 && i + 2 < !line_len && char_at (i + 1) = 120 && is_hex (char_at (i + 2)) then begin
        let j = ref (i + 2) and n = ref 0 in
        while !j < !line_len && is_hex (char_at !j) do
          n := !n * 16 + hex_val (char_at !j); j := !j + 1
        done;
        go !j (TInt !n :: acc)
      end
      else if is_digit c then begin
        let j = ref i and n = ref 0 and big = ref 0.0 in
        while !j < !line_len && is_digit (char_at !j) do
          n := !n * 10 + (char_at !j - 48);
          big := !big *. 10.0 +. float_of_int (char_at !j - 48);   (* the same digits as a float: an int is 31 bits here *)
          j := !j + 1
        done;
        (* a point with a digit after it, or a point at the end as OCaml
           allows in "1.", makes this a float rather than an int; so does an exponent, 1e18 *)
        let is_float = ref false and mant = ref !big in
        (if !j < !line_len && char_at !j = 46 then begin
           is_float := true;
           j := !j + 1;
           let frac = ref 0.0 and scale = ref 1.0 in
           while !j < !line_len && is_digit (char_at !j) do
             scale := !scale *. 10.0;
             frac := !frac *. 10.0 +. float_of_int (char_at !j - 48);
             j := !j + 1
           done;
           mant := !mant +. (if flt_eq !scale 1.0 then 0.0 else !frac /. !scale)
         end);
        (if !j + 1 < !line_len && (char_at !j = 101 || char_at !j = 69)
            && (is_digit (char_at (!j + 1))
                || ((char_at (!j + 1) = 45 || char_at (!j + 1) = 43) && !j + 2 < !line_len && is_digit (char_at (!j + 2)))) then begin
           is_float := true;
           j := !j + 1;
           let neg = char_at !j = 45 in
           (if char_at !j = 45 || char_at !j = 43 then j := !j + 1);
           let ex = ref 0 in
           while !j < !line_len && is_digit (char_at !j) do ex := !ex * 10 + (char_at !j - 48); j := !j + 1 done;
           for _i = 1 to !ex do mant := (if neg then !mant /. 10.0 else !mant *. 10.0) done
         end);
        if !is_float then go !j (TFloat !mant :: acc) else go !j (TInt !n :: acc)
      end else if is_alpha c then begin
        let j = ref i in
        while !j < !line_len && (is_alpha (char_at !j) || is_digit (char_at !j)) do j := !j + 1 done;
        (* a module path: String.length, Sys.readdir -- an upper-case name, a dot and a lower-case letter, one identifier *)
        let upper = c >= 65 && c <= 90 in
        while upper && !j + 1 < !line_len && char_at !j = 46 && is_alpha (char_at (!j + 1)) do
          j := !j + 1;
          while !j < !line_len && (is_alpha (char_at !j) || is_digit (char_at !j)) do j := !j + 1 done
        done;
        go !j (TId (substring i !j) :: acc)
      end else if c = 34 then begin
        (* a string literal.  A backslash escapes the next character, with
           n, r and t meaning newline, return and tab; anything else after
           one stands for itself, which covers the quote and the backslash.
           Escapes change the length, so it is built in a buffer rather
           than cut out of the line. *)
        let b = create_bytes (!line_len + 1) and n = ref 0 and j = ref (i + 1) in
        while !j < !line_len && char_at !j <> 34 do
          let ch = char_at !j in
          if ch = 92 && !j + 1 < !line_len then begin
            let e = char_at (!j + 1) in
            if e = 120 && !j + 3 < !line_len && is_hex (char_at (!j + 2)) && is_hex (char_at (!j + 3)) then begin
              (* \xHH *)
              bytes_set b !n (char_of_int (hex_val (char_at (!j + 2)) * 16 + hex_val (char_at (!j + 3))));
              n := !n + 1; j := !j + 4
            end else begin
              let v = if e = 110 then 10 else if e = 114 then 13
                      else if e = 116 then 9 else e in
              bytes_set b !n (char_of_int v); n := !n + 1; j := !j + 2
            end
          end else begin
            bytes_set b !n (char_of_int ch); n := !n + 1; j := !j + 1
          end
        done;
        if !j >= !line_len then Err "unterminated string"
        else begin
          let r = create_bytes !n in
          for k = 0 to !n - 1 do bytes_set r k (bytes_get b k) done;
          go (!j + 1) (TStr (bytes_to_string r) :: acc)
        end
      end else if c = 39 && i + 2 < !line_len && char_at (i + 1) <> 92 && char_at (i + 2) = 39 then begin
        go (i + 3) (TInt (char_at (i + 1)) :: acc)
      end else if c = 39 && i + 3 < !line_len && char_at (i + 1) = 92 && char_at (i + 3) = 39 then begin
        let e = char_at (i + 2) in
        let v = if e = 110 then 10 else if e = 114 then 13 else if e = 116 then 9
                else if e = 48 then 0 else e in
        go (i + 4) (TInt v :: acc)
      end else if c = 39 && i + 1 < !line_len && is_alpha (char_at (i + 1)) then begin
        let j = ref (i + 1) in
        while !j < !line_len && (is_alpha (char_at !j) || is_digit (char_at !j)) do j := !j + 1 done;
        go !j (TId (substring i !j) :: acc)
      end else begin
        let n = symbol_len i in
        if n = 0 then Err "unexpected character"
        else go (i + n) (TSym (substring i (i + n)) :: acc)
      end
    end
  and rev l acc = match l with [] -> acc | x :: r -> rev r (x :: acc) in
  go 0 []

(* ---- syntax ---- *)
type expr =
  | Int of int
  | Float of float
  | Str of string
  | Bool of bool
  | Var of string
  | Binop of string * expr * expr
  | If of expr * expr * expr
  | Fun of string * expr
  | App of expr * expr
  | Let of bool * string * expr * expr    (* rec?, name, bound, body *)
  | Try of expr * string * expr           (* try e with x -> e: x names the message *)
  | Tuple of expr list
  (* a constructor and its arguments: [] and :: are the list ones, which the
     parser writes for [] and for x :: xs and [a; b; c] *)
  | Con of string * expr list
  | Match of expr * (pat * expr) list
  | Record of (string * expr) list
  | With of expr * (string * expr) list   (* { e with f = v } *)
  | Field of expr * string
  | SetField of expr * string * expr      (* e.f <- v, and r := v is r.contents <- v *)
  | Prim of int * int * expr list         (* an external, applied to all its arguments: kind, code, arguments *)
  | While of expr * expr                  (* while c do b done *)
  | ArrLit of expr list                   (* [| a; b; c |] *)
  | Guard of expr * expr                  (* the body of a match arm that has a when: guard, body *)
  | LetRecs of (string * expr) list * expr   (* let rec f = ... and g = ... in body *)
  | ExnIs of string * expr                (* is this exception that predefined one: Stack_overflow, Not_found, ... *)
  | ExnVal of string                      (* a predefined exception as a value: the global that holds it *)
  | ExnArg of expr                        (* the argument of an exception that carries one *)
  | Reraise of expr
  | For of string * expr * expr * bool * expr   (* for x = lo to hi do b done: up?, or downto *)
and pat =
  | PWild
  | PVar of string
  | PInt of int
  | PBool of bool
  | PTuple of pat list
  | PCon of string * pat list
  | PRec of (string * pat) list

(* A type as it is written in a declaration, before it becomes a ty: the
   declaration is read once and its argument types instantiated afresh at
   every use, so the parameters stay names until then. *)
type tyexp =
  | TEVar of string
  | TECon of string * tyexp list
  | TEArrow of tyexp * tyexp
  | TETuple of tyexp list

(* how many arguments each constructor takes, kept here as well as in the type tables below
   because the parser needs it: Ok (a, b, c) is one argument that is a tuple, where a constructor
   declared with C of a * b * c takes three *)
let ctor_arities : (string * int) list ref = ref [("[]", 0); ("::", 2); ("None", 0); ("Some", 1)]

let rec early_arity c l = match l with
  | [] -> 0 - 1
  | (n, a) :: r -> if string_equal n c then a else early_arity c r

let rec wilds n = if n <= 0 then [] else PWild :: wilds (n - 1)

let rec mem_name (x : string) l = match l with
  | [] -> false
  | y :: r -> string_equal x y || mem_name x r

let keywords = ["try"; "with"; "match"; "type"; "of"; "let"; "rec"; "in"; "if"; "then"; "else"; "fun"; "true"; "false"; "mod"; "begin"; "end"; "land"; "lor"; "lxor"; "lsl"; "lsr"; "while"; "do"; "done"; "for"; "to"; "downto"; "and"; "when"]

let keyword s = mem_name s keywords

let is_sym t s = match t with TSym x -> string_equal x s | _ -> false
let is_kw t s = match t with TId x -> string_equal x s | _ -> false

let rec rev_acc l acc = match l with [] -> acc | x :: r -> rev_acc r (x :: acc)
let rec count_list l = match l with [] -> 0 | _ :: r -> 1 + count_list r
let rec apps f l = match l with [] -> f | a :: r -> apps (App (f, a)) r
(* a constructor starts with a capital, a type variable with a quote *)
let is_ctor s =
  string_length s > 0 && (let c = int_of_char (string_get s 0) in c >= 65 && c <= 90)
  && (let dot = ref false in
      for i = 0 to string_length s - 1 do if string_get s i = '.' then dot := true done;
      if !dot then false else true)
let is_tyvar s = string_length s > 0 && int_of_char (string_get s 0) = 39

let ( ^^ ) a b =
  let n = string_length a and m = string_length b in
  let r = create_bytes (n + m) in
  for i = 0 to n - 1 do bytes_set r i (string_get a i) done;
  for i = 0 to m - 1 do bytes_set r (n + i) (string_get b i) done;
  bytes_to_string r

(* what the parser is looking at, for a message: "expected ) but found then" *)
let tok_str t = match t with
  | TInt _ -> "a number"
  | TFloat _ -> "a number"
  | TStr _ -> "a string"
  | TId x -> x
  | TSym x -> x

let found toks = match toks with
  | t :: r ->
    (* the token it stopped at, and the next few, so a long phrase can be located *)
    let rec more l n = match l with
      | x :: rest when n > 0 -> " " ^^ tok_str x ^^ more rest (n - 1)
      | _ -> "" in
    " but found " ^^ tok_str t ^^ more r 4
  | [] -> " but the line ended"

let expect toks s = match toks with
  | t :: rest -> if is_sym t s || is_kw t s then Ok rest else Err ("expected " ^^ s ^^ found toks)
  | [] -> Err ("expected " ^^ s ^^ found toks)

(* an operator that parses as a comparison but is not one of the six built in *)
let user_cmp_op op =
  string_length op > 1
  && (let c = int_of_char (string_get op 0) in c = 60 || c = 62 || c = 61)
  && not (string_equal op "<>" || string_equal op "<=" || string_equal op ">=" || string_equal op "<-")

let is_op_name toks = match toks with
  | t :: TSym _ :: t2 :: _ -> is_sym t "(" && is_sym t2 ")"
  | _ -> false

(* skip a type written after a colon, up to the parenthesis that closes
   its group: "(x : int -> int)" and "(f : (int -> int) list)" *)
let rec skip_ty toks depth = match toks with
  | [] -> None
  | t :: rest ->
    if is_sym t "(" then skip_ty rest (depth + 1)
    else if is_sym t ")" then (if depth = 1 then Some rest else skip_ty rest (depth - 1))
    else skip_ty rest depth

(* parameters x y z, then a body: fun x -> fun y -> ...  A () parameter is a
   name nothing uses (there is no unit: it is the 0 that a call passes), and
   a type annotation on a parameter, (x : t), is read and dropped. *)
let rec params toks acc = match toks with
  | TId x :: rest when not (keyword x) -> params rest (x :: acc)
  | t :: t2 :: rest when is_sym t "(" && is_sym t2 ")" -> params rest ("_u" :: acc)
  | t :: TId x :: t3 :: rest when is_sym t "(" && is_sym t3 ":" && not (keyword x) ->
    (match skip_ty rest 1 with
     | Some r -> params r (x :: acc)
     | None -> (acc, toks))
  | _ -> (acc, toks)

let rec wrap_funs ps body = match ps with
  | [] -> body
  | p :: rest -> wrap_funs rest (Fun (p, body))

let rec parse_pat toks =
  match parse_pat_app toks with
  | Err e -> Err e
  | Ok (p, rest) ->
    match rest with
    | t :: rest2 when is_sym t "::" ->
      (match parse_pat rest2 with
       | Err e -> Err e
       | Ok (q, rest3) -> Ok (PCon ("::", [p; q]), rest3))
    | _ -> Ok (p, rest)

and parse_pat_app toks = match toks with
  | TId c :: rest when is_ctor c ->
    if starts_pat rest then
      (match parse_pat_atom rest with
       | Err e -> Err e
       | Ok (a, rest2) ->
         Ok (PCon (c, (match a with
                       | PTuple l when early_arity c !ctor_arities <> 1 -> l
                       | PWild when early_arity c !ctor_arities > 1 -> wilds (early_arity c !ctor_arities)
                       | _ -> [a])), rest2))
    else Ok (PCon (c, []), rest)
  | _ -> parse_pat_atom toks

and starts_pat toks = match toks with
  | TInt _ :: _ -> true
  | TId x :: _ -> not (keyword x) || string_equal x "true" || string_equal x "false"
  | t :: _ -> is_sym t "(" || is_sym t "[" || is_sym t "{"
  | [] -> false

and parse_pat_atom toks = match toks with
  | TInt n :: rest -> Ok (PInt n, rest)
  | TId x :: rest when string_equal x "true" -> Ok (PBool true, rest)
  | TId x :: rest when string_equal x "false" -> Ok (PBool false, rest)
  | TId x :: rest when string_equal x "_" -> Ok (PWild, rest)
  | TId c :: rest when is_ctor c -> Ok (PCon (c, []), rest)
  | TId x :: rest when not (keyword x) -> Ok (PVar x, rest)
  | t :: t2 :: rest when is_sym t "[" && is_sym t2 "]" -> Ok (PCon ("[]", []), rest)
  | t :: rest when is_sym t "[" -> parse_pat_list rest
  | t :: rest when is_sym t "{" -> parse_pat_rec rest []
  | t :: t2 :: rest when is_sym t "(" && is_sym t2 ")" -> Ok (PWild, rest)
  | t :: rest when is_sym t "(" ->
    (match parse_pat rest with
     | Err e -> Err e
     | Ok (q, rest2) -> parse_pat_tuple [q] rest2)
  | _ -> Err "syntax error in a pattern"

and parse_pat_tuple acc toks = match toks with
  | t :: rest when is_sym t "," ->
    (match parse_pat rest with
     | Err e -> Err e
     | Ok (q, rest2) -> parse_pat_tuple (q :: acc) rest2)
  | t :: rest when is_sym t ")" ->
    Ok ((match acc with [q] -> q | _ -> PTuple (rev_acc acc [])), rest)
  | _ -> Err "expected , or ) in a pattern"

and parse_pat_rec toks acc = match toks with
  | TId f :: (t :: rest) when not (keyword f) && is_sym t "=" ->
    (match parse_pat rest with
     | Err e -> Err e
     | Ok (q, rest2) ->
       match rest2 with
       | t2 :: rest3 when is_sym t2 ";" -> parse_pat_rec rest3 ((f, q) :: acc)
       | t2 :: rest3 when is_sym t2 "}" -> Ok (PRec (rev_acc ((f, q) :: acc) []), rest3)
       | _ -> Err "expected ; or } in a record pattern")
  (* { x } is shorthand for { x = x } *)
  | TId f :: (t :: rest) when not (keyword f) && is_sym t ";" ->
    parse_pat_rec rest ((f, PVar f) :: acc)
  | TId f :: (t :: rest) when not (keyword f) && is_sym t "}" ->
    Ok (PRec (rev_acc ((f, PVar f) :: acc) []), rest)
  | _ -> Err "expected a field name in a record pattern"

and parse_pat_list toks =
  match parse_pat toks with
  | Err e -> Err e
  | Ok (q, rest) ->
    match rest with
    | t :: rest2 when is_sym t ";" ->
      (match parse_pat_list rest2 with
       | Err e -> Err e
       | Ok (tl, rest3) -> Ok (PCon ("::", [q; tl]), rest3))
    | t :: rest2 when is_sym t "]" -> Ok (PCon ("::", [q; PCon ("[]", [])]), rest2)
    | _ -> Err "expected ; or ] in a list pattern"

let rec parse_expr toks = match toks with
  | t :: rest when is_kw t "let" -> parse_let rest true
  | t :: rest when is_kw t "if" ->
    (match parse_expr rest with
     | Err e -> Err e
     | Ok (c, rest) ->
       match expect rest "then" with
       | Err e -> Err e
       | Ok rest ->
         match parse_expr rest with
         | Err e -> Err e
         | Ok (a, rest) ->
           (* "if c then e" with no else is the 0 that stands for unit *)
           match rest with
           | t2 :: rest2 when is_kw t2 "else" ->
             (match parse_expr rest2 with
              | Err e -> Err e
              | Ok (b, rest3) -> Ok (If (c, a, b), rest3))
           | _ -> Ok (If (c, a, Int 0), rest))
  (* try e with _ -> e2, or "with x -> e2" to bind the failure's message:
     an error anywhere in e -- division by zero, an unbound name, a bad
     operand -- gives e2 instead.  The machine's own exceptions are what
     this is built on: see io/exc.ml. *)
  | t :: rest when is_kw t "try" ->
    (match parse_seq rest with
     | Err e -> Err e
     | Ok (body, rest) ->
       match expect rest "with" with
       | Err e -> Err e
       | Ok rest ->
         let rest = match rest with t2 :: r when is_sym t2 "|" -> r | _ -> rest in
         match rest with
         | TId c :: _ when is_ctor c ->
           (* try e with | Not_found -> a | Invalid_argument _ -> b: the handler tests the
              exception against the predefined ones in turn and raises it again if none is it *)
           (match parse_exn_arms rest with
            | Err e -> Err e
            | Ok (chain, rest) -> Ok (Try (body, "_exn", chain), rest))
         | _ ->
         let (name, rest) = match rest with
           | TId x :: r when not (keyword x) -> (x, r)
           | TSym x :: r when string_equal x "_" -> ("_", r)
           | _ -> ("_", rest) in
         match expect rest "->" with
         | Err e -> Err e
         | Ok rest ->
           match parse_seq rest with
           | Err e -> Err e
           | Ok (handler, rest) -> Ok (Try (body, name, handler), rest))
  | t :: rest when is_kw t "match" ->
    (match parse_scrut rest with
     | Err e -> Err e
     | Ok (scrut, rest) ->
       match expect rest "with" with
       | Err e -> Err e
       | Ok rest ->
         let rest = match rest with t2 :: r when is_sym t2 "|" -> r | _ -> rest in
         match parse_arms rest [] with
         | Err e -> Err e
         | Ok (arms, rest) -> Ok (Match (scrut, arms), rest))
  | t :: rest when is_kw t "while" ->
    (match parse_expr rest with
     | Err e -> Err e
     | Ok (c, rest) ->
       match expect rest "do" with
       | Err e -> Err e
       | Ok rest ->
         match parse_seq rest with
         | Err e -> Err e
         | Ok (b, rest) ->
           match expect rest "done" with
           | Err e -> Err e
           | Ok rest -> Ok (While (c, b), rest))
  | t :: TId x :: t2 :: rest when is_kw t "for" && not (keyword x) && is_sym t2 "=" ->
    (match parse_expr rest with
     | Err e -> Err e
     | Ok (lo, rest) ->
       let (up, rest) = match rest with
         | d :: r when is_kw d "downto" -> (false, r)
         | d :: r when is_kw d "to" -> (true, r)
         | _ -> (true, []) in
       match parse_expr rest with
       | Err e -> Err e
       | Ok (hi, rest) ->
         match expect rest "do" with
         | Err e -> Err e
         | Ok rest ->
           match parse_seq rest with
           | Err e -> Err e
           | Ok (b, rest) ->
             match expect rest "done" with
             | Err e -> Err e
             | Ok rest -> Ok (For (x, lo, hi, up, b), rest))
  | t :: rest when is_kw t "fun" ->
    let (ps, rest) = params rest [] in
    (match ps with
     | [] -> Err "fun needs a parameter"
     | _ ->
       match expect rest "->" with
       | Err e -> Err e
       | Ok rest ->
         match parse_seq rest with
         | Err e -> Err e
         | Ok (body, rest) -> Ok (wrap_funs ps body, rest))
  | _ ->
    match parse_or toks with
    | Err e -> Err e
    | Ok (lhs, rest) ->
      match rest with
      | t :: rest2 when is_sym t ":=" ->
        (match parse_expr rest2 with
         | Err e -> Err e
         | Ok (rhs, rest3) -> Ok (SetField (lhs, "contents", rhs), rest3))
      | t :: rest2 when is_sym t "<-" ->
        (match lhs with
         | Field (b, f) ->
           (match parse_expr rest2 with
            | Err e -> Err e
            | Ok (rhs, rest3) -> Ok (SetField (b, f, rhs), rest3))
         | _ -> Err "the left of <- must be a field")
      | _ -> Ok (lhs, rest)

(* e1; e2 -- a sequence is a let whose name nothing uses.  It sits below
   everything else, as in OCaml: "if c then a; b" is (if c then a); b, while the
   bodies of let, fun, match arms and try, and what is in parentheses or
   begin..end, take the whole sequence.  A ; before a closing token is allowed. *)
and parse_seq toks =
  match parse_expr toks with
  | Err e -> Err e
  | Ok (e, rest) ->
    match rest with
    | t :: rest2 when is_sym t ";" ->
      (match rest2 with
       | [] -> Ok (e, rest2)
       | t2 :: _ when is_kw t2 "end" || is_kw t2 "in" || is_sym t2 ")" || is_sym t2 "|" -> Ok (e, rest2)
       | _ ->
         match parse_seq rest2 with
         | Err m -> Err m
         | Ok (e2, rest3) -> Ok (Let (false, "_", e, e2), rest3))
    | _ -> Ok (e, rest)

(* let [rec] f x y = e [in e]; with need_in false, "in" is optional (top level) *)
and parse_let toks need_in =
  let (recursive, toks) = match toks with
    | t :: rest when is_kw t "rec" -> (true, rest)
    | _ -> (false, toks) in
  match toks with
  | t :: _ when is_sym t "(" && not (is_op_name toks) ->
    (* let (a, b) = e in body: a match with the one arm.  let () = e at the top level is e. *)
    (match parse_pat toks with
     | Err e -> Err e
     | Ok (pat, rest) ->
       match expect rest "=" with
       | Err e -> Err e
       | Ok rest ->
         match parse_seq rest with
         | Err e -> Err e
         | Ok (e1, rest) ->
           match rest with
           | t2 :: r when is_kw t2 "in" ->
             (match parse_seq r with
              | Err e -> Err e
              | Ok (body, rest) -> Ok (Match (e1, [(pat, body)]), rest))
           | _ -> if need_in then Err ("expected in" ^^ found rest) else Ok (e1, rest))
  | _ ->
  match parse_binding toks with
  | Err e -> Err e
  | Ok (name, bound, rest) ->
    match rest with
    | t :: rest2 when is_kw t "and" ->
      (* let a = e1 and b = e2 in body: the bindings do not see each other, so these are
         taken in turn; a mutually recursive let rec is not compiled yet *)
      if recursive then
        (match parse_and_bindings rest2 [] with
         | Err e -> Err e
         | Ok (more, rest3) ->
           let group = (name, bound) :: more in
           match rest3 with
           | t3 :: rest4 when is_kw t3 "in" ->
             (match parse_seq rest4 with
              | Err e -> Err e
              | Ok (body, rest5) -> Ok (LetRecs (group, body), rest5))
           | _ -> if need_in then Err ("expected in" ^^ found rest3) else Ok (LetRecs (group, Var name), rest3))
      else
        (match parse_and_bindings rest2 [] with
         | Err e -> Err e
         | Ok (more, rest3) ->
           match rest3 with
           | t3 :: rest4 when is_kw t3 "in" ->
             (match parse_seq rest4 with
              | Err e -> Err e
              | Ok (body, rest5) ->
                let rec nest l = match l with
                  | [] -> body
                  | (n, b) :: r -> Let (false, n, b, nest r) in
                Ok (nest ((name, bound) :: more), rest5))
           | _ -> Err "expected in after let ... and")
    | t :: rest when is_kw t "in" ->
      (match parse_seq rest with
       | Err e -> Err e
       | Ok (body, rest) -> Ok (Let (recursive, name, bound, body), rest))
    | _ -> if need_in then Err ("expected in" ^^ found rest)
      else Ok (Let (recursive, name, bound, Var name), rest)

(* name params [: type] = expression.  The name may be an operator in parentheses. *)
and parse_binding toks =
  let (name, rest) = match toks with
    | t :: TSym op :: t2 :: rest when is_sym t "(" && is_sym t2 ")" -> (op, rest)
    | TId n :: rest when not (keyword n) -> (n, rest)
    | _ -> ("", toks) in
  if string_equal name "" then Err ("expected a name after let" ^^ found toks)
  else begin
    let (ps, rest) = params rest [] in
    (* a type after the parameters, let x : t = e, is read and dropped *)
    let rec skip_to_eq r depth = match r with
      | [] -> []
      | t :: rest2 ->
        if is_sym t "(" then skip_to_eq rest2 (depth + 1)
        else if is_sym t ")" then skip_to_eq rest2 (depth - 1)
        else if depth = 0 && is_sym t "=" then r
        else skip_to_eq rest2 depth in
    let rest = match rest with
      | t :: r when is_sym t ":" -> skip_to_eq r 0
      | _ -> rest in
    match expect rest "=" with
    | Err e -> Err e
    | Ok rest ->
      match parse_seq rest with
      | Err e -> Err e
      | Ok (bound, rest) -> Ok (name, wrap_funs ps bound, rest)
  end

and parse_and_bindings toks acc =
  match parse_binding toks with
  | Err e -> Err e
  | Ok (n, b, rest) ->
    match rest with
    | t :: rest2 when is_kw t "and" -> parse_and_bindings rest2 ((n, b) :: acc)
    | _ -> Ok (rev_acc ((n, b) :: acc) [], rest)

and parse_exn_arms toks =
  match toks with
  | TId c :: rest when is_ctor c ->
    let (arg, rest) = match rest with
      | TId a :: r when not (keyword a) && not (is_ctor a) -> (Some a, r)
      | TSym a :: r when string_equal a "_" -> (None, r)
      | _ -> (None, rest) in
    (match expect rest "->" with
     | Err e -> Err e
     | Ok rest ->
       match parse_seq rest with
       | Err e -> Err e
       | Ok (h, rest) ->
         let h = match arg with Some v -> Let (false, v, ExnArg (Var "_exn"), h) | None -> h in
         match rest with
         | t :: more when is_sym t "|" ->
           (match parse_exn_arms more with
            | Err e -> Err e
            | Ok (tail, rest2) -> Ok (If (ExnIs (c, Var "_exn"), h, tail), rest2))
         | _ -> Ok (If (ExnIs (c, Var "_exn"), h, Reraise (Var "_exn")), rest))
  | _ ->
    (* a last arm that takes anything: _ -> e, or a name -> e *)
    (match toks with
     | TId _ :: r -> (match expect r "->" with Err e -> Err e | Ok rest -> parse_seq rest)
     | TSym _ :: r -> (match expect r "->" with Err e -> Err e | Ok rest -> parse_seq rest)
     | _ -> Err ("expected an exception pattern" ^^ found toks))

(* match a, b with: the scrutinee is a tuple without its parentheses *)
and parse_scrut toks =
  match parse_expr toks with
  | Err e -> Err e
  | Ok (e, rest) ->
    match rest with
    | t :: _ when is_sym t "," ->
      let rec more acc r = match r with
        | t2 :: r2 when is_sym t2 "," ->
          (match parse_expr r2 with
           | Err m -> Err m
           | Ok (e2, r3) -> more (e2 :: acc) r3)
        | _ -> Ok (Tuple (rev_acc acc []), r) in
      more [e] rest
    | _ -> Ok (e, rest)

(* a pattern, and any , patterns after it: | Ok a, Err b -> ... *)
and parse_pat_tup toks =
  match parse_pat toks with
  | Err e -> Err e
  | Ok (q, rest) ->
    match rest with
    | t :: _ when is_sym t "," ->
      let rec more acc r = match r with
        | t2 :: r2 when is_sym t2 "," ->
          (match parse_pat r2 with
           | Err m -> Err m
           | Ok (q2, r3) -> more (q2 :: acc) r3)
        | _ -> Ok (PTuple (rev_acc acc []), r) in
      more [q] rest
    | _ -> Ok (q, rest)

and parse_arms toks acc =
  match parse_pat_tup toks with
  | Err e -> Err e
  | Ok (q, rest) ->
    (* A | B -> e: alternatives that share a body are one arm each, with the body repeated *)
    let rec alts rest ps = match rest with
      | t :: more when is_sym t "|" ->
        (match parse_pat more with
         | Err e -> Err e
         | Ok (q2, r2) -> alts r2 (q2 :: ps))
      | _ -> Ok (ps, rest) in
    match alts rest [q] with
    | Err e -> Err e
    | Ok (ps, rest) ->
      (* p when guard -> e *)
      let guarded = match rest with
        | t :: g when is_kw t "when" ->
          (match parse_expr g with
           | Err e -> Err e
           | Ok (ge, r) -> Ok (Some ge, r))
        | _ -> Ok (None, rest) in
      match guarded with
      | Err e -> Err e
      | Ok (guard, rest) ->
        match expect rest "->" with
        | Err e -> Err e
        | Ok rest ->
          match parse_seq rest with
          | Err e -> Err e
          | Ok (body, rest) ->
            let body = match guard with Some g -> Guard (g, body) | None -> body in
            let rec add l acc = match l with [] -> acc | p :: r -> add r ((p, body) :: acc) in
            let acc = add (rev_acc ps []) acc in
            match rest with
            | t :: rest2 when is_sym t "|" -> parse_arms rest2 acc
            | _ -> Ok (rev_acc acc [], rest)

(* a && b and a || b are if a then b else false and if a then true else b *)
and parse_or toks =
  match parse_and toks with
  | Err e -> Err e
  | Ok (a, rest) ->
    match rest with
    | t :: rest2 when is_sym t "||" ->
      (match parse_or rest2 with
       | Err e -> Err e
       | Ok (b, rest3) -> Ok (If (a, Bool true, b), rest3))
    | _ -> Ok (a, rest)

and parse_and toks =
  match parse_cmp toks with
  | Err e -> Err e
  | Ok (a, rest) ->
    match rest with
    | t :: rest2 when is_sym t "&&" ->
      (match parse_and rest2 with
       | Err e -> Err e
       | Ok (b, rest3) -> Ok (If (a, b, Bool false), rest3))
    | _ -> Ok (a, rest)

and parse_cmp toks =
  match parse_concat toks with
  | Err e -> Err e
  | Ok (a, rest) ->
    match rest with
    | TSym op :: rest2 when string_equal op "=" || string_equal op "<>" || string_equal op "<"
                           || string_equal op ">" || string_equal op "<=" || string_equal op ">=" ->
      (match parse_concat rest2 with
       | Err e -> Err e
       | Ok (b, rest3) -> Ok (Binop (op, a, b), rest3))
    (* an operator of the program's own that starts like a comparison: <. <=. =. *)
    | TSym op :: rest2 when user_cmp_op op ->
      (match parse_concat rest2 with
       | Err e -> Err e
       | Ok (b, rest3) -> Ok (App (App (Var op, a), b), rest3))
    | _ -> Ok (a, rest)

(* @ and ^ and what starts with them: right-associative, looser than ::, tighter
   than a comparison.  The operator is a function the program defines. *)
and parse_concat toks =
  match parse_cons toks with
  | Err e -> Err e
  | Ok (a, rest) ->
    match rest with
    | TSym op :: rest2 when string_length op > 0 && (string_get op 0 = '@' || string_get op 0 = '^') ->
      (match parse_concat rest2 with
       | Err e -> Err e
       | Ok (b, rest3) -> Ok (App (App (Var op, a), b), rest3))
    | _ -> Ok (a, rest)

(* :: binds tighter than a comparison and looser than +, and associates to
   the right, so 1 :: 2 :: xs is 1 :: (2 :: xs) *)
and parse_cons toks =
  match parse_arith toks with
  | Err e -> Err e
  | Ok (a, rest) ->
    match rest with
    | t :: rest2 when is_sym t "::" ->
      (match parse_cons rest2 with
       | Err e -> Err e
       | Ok (b, rest3) -> Ok (Con ("::", [a; b]), rest3))
    | _ -> Ok (a, rest)

and parse_arith toks =
  match parse_term toks with
  | Err e -> Err e
  | Ok (a, rest) -> arith_more a rest
and arith_more a toks = match toks with
  | TSym op :: rest when string_equal op "+" || string_equal op "-"
                        || string_equal op "+." || string_equal op "-." ->
    (match parse_term rest with
     | Err e -> Err e
     | Ok (b, rest) -> arith_more (Binop (op, a, b)) rest)
  | _ -> Ok (a, toks)

and parse_term toks =
  match parse_shift toks with
  | Err e -> Err e
  | Ok (a, rest) -> term_more a rest
and term_more a toks = match toks with
  | t :: rest when is_sym t "*" || is_sym t "/" || is_kw t "mod"
                   || is_sym t "*." || is_sym t "/."
                   || is_kw t "land" || is_kw t "lor" || is_kw t "lxor" ->
    let op = match t with TSym s -> s | TId s -> s | _ -> "mod" in
    (match parse_shift rest with
     | Err e -> Err e
     | Ok (b, rest) -> term_more (Binop (op, a, b)) rest)
  | _ -> Ok (a, toks)

(* lsl and lsr bind tighter than * and associate to the right *)
and parse_shift toks =
  match parse_app toks with
  | Err e -> Err e
  | Ok (a, rest) ->
    match rest with
    | t :: rest2 when is_kw t "lsl" || is_kw t "lsr" ->
      let op = match t with TId s -> s | _ -> "lsl" in
      (match parse_shift rest2 with
       | Err e -> Err e
       | Ok (b, rest3) -> Ok (Binop (op, a, b), rest3))
    | _ -> Ok (a, rest)

and parse_app toks =
  match parse_sel toks with
  | Err e -> Err e
  | Ok (f, rest) -> app_more f rest

(* an atom and any field selections after it: f p.x is f (p.x) *)
and parse_sel toks =
  match parse_atom toks with
  | Err e -> Err e
  | Ok (a, rest) -> sel_more a rest
and sel_more a toks = match toks with
  | t :: (TId f :: rest) when is_sym t "." && not (keyword f) ->
    sel_more (Field (a, f)) rest
  | _ -> Ok (a, toks)

and app_more f toks =
  if starts_atom toks then
    match parse_sel toks with
    | Err e -> Err e
    | Ok (a, rest) ->
      let applied = match f with
        | Con (c, []) -> Con (c, (match a with
                                  | Tuple l when early_arity c !ctor_arities <> 1 -> l
                                  | _ -> [a]))
        | _ -> App (f, a) in
      app_more applied rest
  else Ok (f, toks)
and starts_atom toks = match toks with
  | TInt _ :: _ -> true
  | TFloat _ :: _ -> true
  | TStr _ :: _ -> true
  | TId x :: _ -> not (keyword x) || string_equal x "true" || string_equal x "false"
  | t :: _ -> is_sym t "(" || is_sym t "[" || is_sym t "{" || is_sym t "!"
  | [] -> false

and parse_atom toks = match toks with
  | TInt n :: rest -> Ok (Int n, rest)
  | TFloat f :: rest -> Ok (Float f, rest)
  | TStr s :: rest -> Ok (Str s, rest)
  | TId x :: rest when string_equal x "true" -> Ok (Bool true, rest)
  | TId x :: rest when string_equal x "false" -> Ok (Bool false, rest)
  | TId c :: rest when is_ctor c -> Ok (Con (c, []), rest)
  (* ref e is { contents = e }, !r is r.contents and r := e is r.contents <- e:
     the references of OCaml are a one-field record, and so they are here *)
  | TId x :: rest when string_equal x "ref" -> Ok (Fun ("_r", Record [("contents", Var "_r")]), rest)
  | TSym x :: rest when string_equal x "!" ->
    (match parse_atom rest with
     | Err e -> Err e
     | Ok (a, rest) -> Ok (Field (a, "contents"), rest))
  | TId x :: rest when not (keyword x) -> Ok (Var x, rest)
  (* the empty array: [||] (its || lexes as one operator) or [| |] *)
  | t :: t2 :: t3 :: rest when is_sym t "[" && is_sym t2 "||" && is_sym t3 "]" -> Ok (ArrLit [], rest)
  | t :: t2 :: t3 :: t4 :: rest when is_sym t "[" && is_sym t2 "|" && is_sym t3 "|" && is_sym t4 "]" -> Ok (ArrLit [], rest)
  | t :: t2 :: rest when is_sym t "[" && is_sym t2 "|" -> parse_arr_lit rest []
  | t :: t2 :: rest when is_sym t "[" && is_sym t2 "]" -> Ok (Con ("[]", []), rest)
  | t :: rest when is_sym t "[" -> parse_list_lit rest
  (* a field list starts "name =", anything else is the record to update *)
  | t :: (TId f :: (t2 :: rest)) when is_sym t "{" && not (keyword f) && is_sym t2 "=" ->
    parse_rec_lit (TId f :: (t2 :: rest)) []
  | t :: rest when is_sym t "{" ->
    (match parse_expr rest with
     | Err e -> Err e
     | Ok (base, rest2) ->
       match expect rest2 "with" with
       | Err _ -> Err "expected = or with in a record"
       | Ok rest3 ->
         match parse_rec_lit rest3 [] with
         | Err e -> Err e
         | Ok (r, rest4) ->
           match r with
           | Record fs -> Ok (With (base, fs), rest4)
           | _ -> Err "expected fields after with")
  | TSym x :: rest when string_equal x "~-." ->
    (match parse_atom rest with
     | Err e -> Err e
     | Ok (a, rest) -> Ok (Binop ("-.", Float 0.0, a), rest))
  | TSym x :: rest when string_equal x "~-" ->
    (match parse_atom rest with
     | Err e -> Err e
     | Ok (a, rest) -> Ok (Binop ("-", Int 0, a), rest))
  | TSym s :: TFloat f :: rest when string_equal s "-" -> Ok (Float (~-. f), rest)
  | TSym s :: rest when string_equal s "-" ->
    (match parse_atom rest with
     | Err e -> Err e
     | Ok (a, rest) -> Ok (Binop ("-", Int 0, a), rest))
  (* () is the argument of a niladic builtin such as ms (); the language has
     no unit, so it is 0 *)
  | t :: t2 :: rest when is_sym t "(" && is_sym t2 ")" -> Ok (Int 0, rest)
  | t :: rest when is_kw t "begin" ->
    (match parse_seq rest with
     | Err e -> Err e
     | Ok (e, rest2) ->
       match rest2 with
       | t2 :: rest3 when is_kw t2 "end" -> Ok (e, rest3)
       | _ -> Err "expected end")
  | t :: rest when is_sym t "(" ->
    (match parse_seq rest with
     | Err e -> Err e
     | Ok (e, rest) -> parse_tuple_rest [e] rest)
  | _ -> Err ("syntax error" ^^ found toks)

and parse_tuple_rest acc toks = match toks with
  | t :: rest when is_sym t "," ->
    (match parse_expr rest with
     | Err e -> Err e
     | Ok (e, rest) -> parse_tuple_rest (e :: acc) rest)
  | t :: rest when is_sym t ")" ->
    Ok ((match acc with [e] -> e | _ -> Tuple (rev_acc acc [])), rest)
  | _ -> Err ("expected , or )" ^^ found toks)

and parse_rec_lit toks acc = match toks with
  | TId f :: (t :: rest) when not (keyword f) && is_sym t "=" ->
    (match parse_expr rest with
     | Err e -> Err e
     | Ok (v, rest2) ->
       match rest2 with
       | t2 :: rest3 when is_sym t2 ";" -> parse_rec_lit rest3 ((f, v) :: acc)
       | t2 :: rest3 when is_sym t2 "}" -> Ok (Record (rev_acc ((f, v) :: acc) []), rest3)
       | _ -> Err "expected ; or } in a record")
  | TId f :: (t :: rest) when not (keyword f) && is_sym t ";" ->
    parse_rec_lit rest ((f, Var f) :: acc)
  | TId f :: (t :: rest) when not (keyword f) && is_sym t "}" ->
    Ok (Record (rev_acc ((f, Var f) :: acc) []), rest)
  | _ -> Err "expected a field name in a record"

and parse_arr_lit toks acc =
  match parse_expr toks with
  | Err e -> Err e
  | Ok (e, rest) ->
    match rest with
    | t :: rest2 when is_sym t ";" -> parse_arr_lit rest2 (e :: acc)
    | t :: t2 :: rest2 when is_sym t "|" && is_sym t2 "]" -> Ok (ArrLit (rev_acc (e :: acc) []), rest2)
    | _ -> Err ("expected ; or |] in an array" ^^ found rest)

and parse_list_lit toks =
  match parse_expr toks with
  | Err e -> Err e
  | Ok (e, rest) ->
    match rest with
    | t :: rest2 when is_sym t ";" ->
      (match parse_list_lit rest2 with
       | Err e -> Err e
       | Ok (tl, rest3) -> Ok (Con ("::", [e; tl]), rest3))
    | t :: rest2 when is_sym t "]" -> Ok (Con ("::", [e; Con ("[]", [])]), rest2)
    | _ -> Err "expected ; or ] in a list"

(* ---- the types written in a declaration ---- *)
let rec parse_tyexp toks =
  match parse_ty_tuple toks with
  | Err e -> Err e
  | Ok (a, rest) ->
    match rest with
    | t :: rest2 when is_sym t "->" ->
      (match parse_tyexp rest2 with
       | Err e -> Err e
       | Ok (b, rest3) -> Ok (TEArrow (a, b), rest3))
    | _ -> Ok (a, rest)

and parse_ty_tuple toks =
  match parse_ty_app toks with
  | Err e -> Err e
  | Ok (a, rest) -> ty_tuple_more [a] rest
and ty_tuple_more acc toks = match toks with
  | t :: rest when is_sym t "*" ->
    (match parse_ty_app rest with
     | Err e -> Err e
     | Ok (a, rest2) -> ty_tuple_more (a :: acc) rest2)
  | _ -> Ok ((match acc with [a] -> a | _ -> TETuple (rev_acc acc [])), toks)

(* the argument comes first and can repeat: int list, int list list *)
and parse_ty_app toks =
  match parse_ty_atom toks with
  | Err e -> Err e
  | Ok (a, rest) -> ty_app_more a rest
and ty_app_more a toks = match toks with
  | TId n :: rest when not (keyword n) && not (is_tyvar n) -> ty_app_more (TECon (n, [a])) rest
  | _ -> Ok (a, toks)

and parse_ty_atom toks = match toks with
  | TId v :: rest when is_tyvar v -> Ok (TEVar v, rest)
  | TId n :: rest when not (keyword n) -> Ok (TECon (n, []), rest)
  | t :: rest when is_sym t "(" ->
    (match parse_tyexp rest with
     | Err e -> Err e
     | Ok (a, rest2) -> ty_paren [a] rest2)
  | _ -> Err "syntax error in a type"
and ty_paren acc toks = match toks with
  | t :: rest when is_sym t "," ->
    (match parse_tyexp rest with
     | Err e -> Err e
     | Ok (a, rest2) -> ty_paren (a :: acc) rest2)
  | t :: rest when is_sym t ")" ->
    (match acc with
     | [a] -> Ok (a, rest)
     (* several arguments are written before the name: (int, string) table *)
     | _ ->
       match rest with
       | TId n :: rest2 when not (keyword n) && not (is_tyvar n) ->
         Ok (TECon (n, rev_acc acc []), rest2)
       | _ -> Err "expected a type name after (...)")
  | _ -> Err "expected , or ) in a type"

(* type 'a option = None | Some of 'a  -- the name, its parameters, and a
   constructor list, each with the types of its arguments *)
(* type t = <a type expression>: an abbreviation, which is expanded where it is used *)
let aliases : (string * (string list * tyexp)) list ref = ref []

let parse_typedecl toks =
  let (ps, toks) = match toks with
    | TId v :: rest when is_tyvar v -> ([v], rest)
    | t :: rest when is_sym t "(" ->
      let rec go toks acc = match toks with
        | TId v :: (t2 :: r) when is_tyvar v && is_sym t2 "," -> go r (v :: acc)
        | TId v :: (t2 :: r) when is_tyvar v && is_sym t2 ")" -> (rev_acc (v :: acc) [], r)
        | _ -> ([], toks) in
      go rest []
    | _ -> ([], toks) in
  match toks with
  | TId name :: rest when not (keyword name) && not (is_tyvar name) ->
    (match expect rest "=" with
     | Err e -> Err e
     | Ok rest ->
       match rest with
       | TId first :: _ when not (is_ctor first) && not (keyword first) ->
         (* an abbreviation, type t = int list *)
         (match parse_tyexp rest with
          | Err e -> Err e
          | Ok (te, rest2) ->
            aliases := (name, (ps, te)) :: !aliases;
            Ok (name, ps, [], [], rest2))
       | t0 :: _ when is_sym t0 "(" ->
         (match parse_tyexp rest with
          | Err e -> Err e
          | Ok (te, rest2) ->
            aliases := (name, (ps, te)) :: !aliases;
            Ok (name, ps, [], [], rest2))
       | t :: rest1 when is_sym t "{" ->
         (* a record: fields and their types, rather than constructors *)
         let rec flds toks acc =
           let toks = match toks with TId m :: r when string_equal m "mutable" -> r | _ -> toks in
           match toks with
           | TId f :: (t2 :: rest2) when not (keyword f) && is_sym t2 ":" ->
             (match parse_tyexp rest2 with
              | Err e -> Err e
              | Ok (te, rest3) ->
                match rest3 with
                | t3 :: rest4 when is_sym t3 ";" -> flds rest4 ((f, te) :: acc)
                | t3 :: rest4 when is_sym t3 "}" ->
                  Ok (name, ps, [], rev_acc ((f, te) :: acc) [], rest4)
                | _ -> Err "expected ; or } in a record type")
           | _ -> Err "expected a field name and its type" in
         flds rest1 []
       | _ ->
       let rest = match rest with t :: r when is_sym t "|" -> r | _ -> rest in
       let rec arms toks acc = match toks with
         | TId c :: (t :: rest2) when is_ctor c && is_kw t "of" ->
           (match parse_tyexp rest2 with
            | Err e -> Err e
            | Ok (te, rest3) ->
              (* C of a * b takes two arguments, not one pair *)
              let l = match te with TETuple parts -> parts | _ -> [te] in
              more ((c, l) :: acc) rest3)
         | TId c :: rest2 when is_ctor c -> more ((c, []) :: acc) rest2
         (* the usual slip: false, true, or any other ordinary name, which
            the parser tells apart from a constructor by its first letter *)
         | TId x :: _ when not (is_tyvar x) ->
           Err (x ^^ " cannot be a constructor: they start with a capital letter")
         | _ -> Err "expected a constructor name"
       and more acc toks = match toks with
         | t :: rest2 when is_sym t "|" -> arms rest2 acc
         | _ -> Ok (name, ps, rev_acc acc [], [], toks) in
       arms rest [])
  | _ -> Err "expected a type name"

(* external name : type = "primitive" ["native name"]; name may be an operator in
   parentheses, which is skipped to the closing one and answered with "" *)
let rec skip_strs l = match l with TStr _ :: r -> skip_strs r | _ -> l

let parse_external toks =
  let (name, rest) = match toks with
    | t :: rest when is_sym t "(" ->
      let rec skip r = match r with
        | [] -> ("", [])
        | t2 :: r2 -> if is_sym t2 ")" then ("", r2) else skip r2 in
      skip rest
    | TId x :: rest when not (keyword x) -> (x, rest)
    | _ -> ("?", toks) in
  if string_equal name "?" then Err "expected a name after external"
  else
    match expect rest ":" with
    | Err e -> Err e
    | Ok rest ->
      match parse_tyexp rest with
      | Err e -> Err e
      | Ok (te, rest) ->
        match expect rest "=" with
        | Err e -> Err e
        | Ok rest ->
          match rest with
          | TStr p :: more -> Ok (name, te, p, skip_strs more)
          | _ -> Err "expected the primitive's name in quotes"

let not_b (a : bool) = if a then false else true

(* ---- evaluation ---- *)
type value =
  | VInt of int
  | VFloat of float
  (* name, how many arguments it wants, and the ones it has been given:
     a builtin is an ordinary value, so "let sin x = x" shadows it and
     "atan2 1." is a function waiting for its second argument *)
  | VBuiltin of string * int * value list
  | VBool of bool
  | VStr of string                        (* a caught failure's message *)
  | VClosure of string * expr * env ref   (* the ref lets a let rec see itself *)
  | VTuple of value list
  | VCon of string * value list
  | VRec of (string * value) list
and env = (string * value) list


(* The ones the FPU makes worth having.  Everything here is either a float
   function or a conversion; the types are seeded into the session below so
   that inference knows them without a declaration. *)
(* Set once the loader below is in scope.  boot returns only if it could
   not start; a successful one never comes back, because the machine it
   would return to has been replaced. *)

(* set once the disk and the evaluator are both in scope *)
let fs_put = ref (fun (_ : string) (_ : string) -> 0)
let fs_get : (string -> string result) ref = ref (fun (_ : string) -> Err "no filing system")
let fs_run = ref (fun (_ : string) -> 0)
let fs_ls = ref (fun (_ : int) -> 0)


let is_comparison op =
  string_equal op "=" || string_equal op "<>" || string_equal op "<"
  || string_equal op ">" || string_equal op "<=" || string_equal op ">="


(* ---- types ----
   Hindley-Milner, so that "1 +. 2" is refused before it is run and a
   function's type is worked out rather than declared.  Type variables are
   mutable cells: unification points one at the type it turned out to be,
   and everything downstream follows the link.  Generalisation is the plain
   rule -- a let quantifies the variables its right-hand side left free that
   the environment does not also mention -- which is enough for a REPL and
   costs no levels to track. *)
type ty =
  | TInt
  | TBool
  | TFloat
  | TString
  | TArrow of ty * ty
  (* a declared type and its arguments: int list is TCon ("list", [TInt]) *)
  | TCon of string * ty list
  | TTuple of ty list
  | TVar of tv ref
and tv = Unbound of int | Link of ty

let tvar_count = ref 0
let fresh_tv () =
  tvar_count := !tvar_count + 1;
  TVar (ref (Unbound !tvar_count))

let rec repr t = match t with
  | TVar r -> (match r.contents with Link u -> repr u | Unbound _ -> t)
  | _ -> t

let rec occurs id t = match repr t with
  | TVar r -> (match r.contents with Unbound i -> i = id | Link _ -> false)
  | TArrow (a, b) -> occurs id a || occurs id b
  | TCon (_, l) -> occurs_list id l
  | TTuple l -> occurs_list id l
  | _ -> false
and occurs_list id l = match l with
  | [] -> false
  | x :: r -> occurs id x || occurs_list id r

(* Type variables are numbered as they are created, so a type printed on its
   own would start at whatever the counter had reached: 'g for the first one
   the session happens to show.  Naming them in order of appearance instead
   gives 'a, 'b, ... per type, which is what OCaml prints and what anyone
   reading it expects. *)
let type_name t =
  let seen = ref [] and next = ref 0 in
  let rec index_of (i : int) l = match l with
    | [] ->
      let k = !next in
      next := k + 1;
      seen := (i, k) :: !seen;
      k
    | (j, k) :: r -> if i = j then k else index_of i r in
  let letter i =
    let b = create_bytes 1 in
    bytes_set b 0 (char_of_int (97 + i mod 26));
    bytes_to_string b in
  let rec go t = match repr t with
    | TInt -> "int"
    | TBool -> "bool"
    | TFloat -> "float"
    | TString -> "string"
    | TVar r -> (match r.contents with
                 | Unbound i -> "'" ^^ letter (index_of i !seen)
                 | Link u -> go u)
    | TArrow (a, b) ->
      let l = (match repr a with TArrow _ -> "(" ^^ go a ^^ ")" | _ -> go a) in
      let r = go b in
      l ^^ " -> " ^^ r
    (* int list, (int, string) table, and a tuple or an arrow argument
       parenthesised so that (int -> int) list does not read as int -> int list *)
    | TCon (n, []) -> n
    | TCon (n, [a]) -> let l = atom a in l ^^ " " ^^ n
    | TCon (n, l) -> "(" ^^ commas l ^^ ") " ^^ n
    | TTuple l -> stars l
  and atom t = match repr t with
    | TArrow _ -> "(" ^^ go t ^^ ")"
    | TTuple _ -> "(" ^^ go t ^^ ")"
    | _ -> go t
  and commas l = match l with
    | [] -> ""
    | [a] -> go a
    | a :: r -> let h = go a in h ^^ ", " ^^ commas r
  and stars l = match l with
    | [] -> ""
    | [a] -> atom a
    | a :: r -> let h = atom a in h ^^ " * " ^^ stars r in
  go t

let rec unify a b =
  let ra = repr a and rb = repr b in
  match ra, rb with
  | TInt, TInt -> Ok ()
  | TBool, TBool -> Ok ()
  | TFloat, TFloat -> Ok ()
  | TString, TString -> Ok ()
  | TArrow (a1, a2), TArrow (b1, b2) ->
    (match unify a1 b1 with Err m -> Err m | Ok () -> unify a2 b2)
  | TCon (n1, l1), TCon (n2, l2) when string_equal n1 n2 ->
    unify_list l1 l2 ra rb
  | TTuple l1, TTuple l2 -> unify_list l1 l2 ra rb
  | TVar r, _ ->
    (match r.contents with
     | Unbound i ->
       (* the same variable on both sides: every cell carries a distinct
          number, so the numbers answer this without physical equality *)
       let same = match rb with
         | TVar q -> (match q.contents with Unbound j -> i = j | Link _ -> false)
         | _ -> false in
       if same then Ok ()
       else if occurs i rb then Err "this would make a type that contains itself"
       else begin r.contents <- Link rb; Ok () end
     | Link u -> unify u rb)
  | _, TVar _ -> unify rb ra
  | _ ->
    Err ("this expression has type " ^^ type_name rb
         ^^ " but was expected to have type " ^^ type_name ra)
and unify_list l1 l2 ra rb = match l1, l2 with
  | [], [] -> Ok ()
  | a :: r1, b :: r2 ->
    (match unify a b with Err m -> Err m | Ok () -> unify_list r1 r2 ra rb)
  | _ ->
    Err ("this expression has type " ^^ type_name rb
         ^^ " but was expected to have type " ^^ type_name ra)

(* A scheme is a type with some of its variables quantified; instantiating
   gives each of them a fresh cell, which is what lets "let id x = x" serve
   an int in one place and a float in another. *)
type scheme = Forall of int list * ty

let rec mem_int (x : int) (l : int list) =
  match l with [] -> false | y :: r -> x = y || mem_int x r

let rec free_ty t acc = match repr t with
  | TVar r -> (match r.contents with
               | Unbound i -> if mem_int i acc then acc else i :: acc
               | Link u -> free_ty u acc)
  | TArrow (a, b) -> free_ty b (free_ty a acc)
  | TCon (_, l) -> free_tys l acc
  | TTuple l -> free_tys l acc
  | _ -> acc
and free_tys l acc = match l with
  | [] -> acc
  | t :: r -> free_tys r (free_ty t acc)

let rec free_env env acc = match env with
  | [] -> acc
  | (_, Forall (q, t)) :: rest ->
    let here = free_ty t [] in
    let rec keep l a = match l with
      | [] -> a
      | i :: r -> keep r (if mem_int i q || mem_int i a then a else i :: a) in
    free_env rest (keep here acc)

let generalize env t =
  let ft = free_ty t [] and fe = free_env env [] in
  let rec keep l a = match l with
    | [] -> a
    | i :: r -> keep r (if mem_int i fe then a else i :: a) in
  Forall (keep ft [], t)

let instantiate sc = match sc with
  | Forall ([], t) -> t
  | Forall (q, t) ->
    let subst = ref [] in
    let rec fresh_for (i : int) l = match l with
      | [] -> let v = fresh_tv () in subst := (i, v) :: !subst; v
      | (j, v) :: r -> if i = j then v else fresh_for i r in
    let rec go t = match repr t with
      | TVar r -> (match r.contents with
                   | Unbound i -> if mem_int i q then fresh_for i !subst else t
                   | Link u -> go u)
      | TArrow (a, b) -> TArrow (go a, go b)
      | TCon (n, l) -> TCon (n, go_list l)
      | TTuple l -> TTuple (go_list l)
      | u -> u
    and go_list l = match l with [] -> [] | t :: r -> go t :: go_list r in
    go t

let rec lookup_scheme env x = match env with
  | [] -> Err ("unbound " ^^ x)
  | (y, sc) :: rest -> if string_equal x y then Ok (instantiate sc) else lookup_scheme rest x

(* ---- declared constructors ----
   Each one records the type it builds, that type's parameters, and the
   types of its arguments as they were written.  A use instantiates them:
   every parameter gets a fresh variable, so "Some 1" and "Some 1.0" are
   both fine and neither fixes the other.  [] and :: are the list type,
   declared here rather than built into the checker. *)
let constructors : (string * (string * string list * tyexp list)) list ref =
  ref [ ("[]", ("list", ["'a"], []));
        ("::", ("list", ["'a"], [TEVar "'a"; TECon ("list", [TEVar "'a"])]));
        ("None", ("option", ["'a"], []));
        ("Some", ("option", ["'a"], [TEVar "'a"])) ]

(* field name -> the record type it belongs to, that type's parameters, and
   the field's own type.  A field is looked up by name alone, so the last
   declaration of a name wins, as it does in OCaml. *)
let fields : (string * (string * string list * tyexp)) list ref = ref [("contents", ("ref", ["'a"], TEVar "'a"))]
(* record type name -> its fields in declaration order, for printing *)
let rec_order : (string * string list) list ref = ref [("ref", ["contents"])]
(* a type's constructors in the order they were declared, which is what
   decides their tags: the constant ones are numbered among themselves and
   the others among themselves *)
let type_ctors : (string * string list) list ref = ref [("list", ["[]"; "::"]); ("option", ["None"; "Some"])]

let rec find_rec_order l n = match l with
  | [] -> Err ("unknown record type " ^^ n)
  | (m, fs) :: r -> if string_equal m n then Ok fs else find_rec_order r n

let rec mem_field f l = match l with
  | [] -> false
  | (g, _) :: r -> string_equal f g || mem_field f r

let rec all_present want fs = match want with
  | [] -> true
  | f :: r -> mem_field f fs && all_present r fs

let rec find_field l f = match l with
  | [] -> Err ("unbound field " ^^ f)
  | (n, d) :: r -> if string_equal n f then Ok d else find_field r f

let rec find_ctor l c = match l with
  | [] -> Err ("unbound constructor " ^^ c)
  | (n, d) :: r -> if string_equal n c then Ok d else find_ctor r c

let rec find_alias n l = match l with
  | [] -> None
  | (m, d) :: r -> if string_equal m n then Some d else find_alias n r

let rec bind_params ps tys = match ps, tys with
  | p :: pr, t :: tr -> (p, t) :: bind_params pr tr
  | _, _ -> []

let rec lookup_sub sub v = match sub with
  | [] -> fresh_tv ()
  | (n, t) :: r -> if string_equal n v then t else lookup_sub r v

let rec ty_of_texp sub te = match te with
  | TEVar v -> lookup_sub sub v
  | TECon (n, []) when string_equal n "int" || string_equal n "unit" || string_equal n "char" -> TInt
  | TECon (n, []) when string_equal n "bool" -> TBool
  | TECon (n, []) when string_equal n "float" -> TFloat
  | TECon (n, []) when string_equal n "string" -> TString
  | TECon (n, l) ->
    (match find_alias n !aliases with
     | Some (ps, body) -> ty_of_texp (bind_params ps (ty_of_texps sub l)) body
     | None -> TCon (n, ty_of_texps sub l))
  | TEArrow (a, b) -> TArrow (ty_of_texp sub a, ty_of_texp sub b)
  | TETuple l -> TTuple (ty_of_texps sub l)
and ty_of_texps sub l = match l with
  | [] -> []
  | t :: r -> ty_of_texp sub t :: ty_of_texps sub r

let rec fresh_sub ps = match ps with
  | [] -> []
  | v :: r -> (v, fresh_tv ()) :: fresh_sub r

let rec sub_tys sub ps = match ps with
  | [] -> []
  | v :: r -> lookup_sub sub v :: sub_tys sub r

(* what a use of this constructor takes, and what it builds *)
let ctor_types c = match find_ctor !constructors c with
  | Err m -> Err m
  | Ok (tname, ps, args) ->
    let sub = fresh_sub ps in
    Ok (ty_of_texps sub args, TCon (tname, sub_tys sub ps))

(* the record type a field belongs to, and that field's type, both fresh *)
let field_types f = match find_field !fields f with
  | Err m -> Err m
  | Ok (tname, ps, te) ->
    let sub = fresh_sub ps in
    Ok (TCon (tname, sub_tys sub ps), ty_of_texp sub te)

(* the predefined exceptions: the global slot each has in every image (runtime/caml/fail.h), and
   whether it carries an argument, so that its identity is the first field of the value *)
let exn_slot c =
  if string_equal c "Out_of_memory" then 0 else if string_equal c "Sys_error" then 1
  else if string_equal c "Failure" then 2 else if string_equal c "Invalid_argument" then 3
  else if string_equal c "End_of_file" then 4 else if string_equal c "Division_by_zero" then 5
  else if string_equal c "Not_found" then 6 else if string_equal c "Match_failure" then 7
  else if string_equal c "Stack_overflow" then 8 else if string_equal c "Sys_blocked_io" then 9
  else if string_equal c "Assert_failure" then 10 else if string_equal c "Undefined_recursive_module" then 11
  else 0 - 1

let exn_has_arg c =
  string_equal c "Sys_error" || string_equal c "Failure" || string_equal c "Invalid_argument"
  || string_equal c "Match_failure" || string_equal c "Assert_failure"

let int_op op =
  string_equal op "+" || string_equal op "-" || string_equal op "*"
  || string_equal op "/" || string_equal op "mod"
  || string_equal op "land" || string_equal op "lor" || string_equal op "lxor"
  || string_equal op "lsl" || string_equal op "lsr"

let rec infer env e = match e with
  | Int _ -> Ok TInt
  | Float _ -> Ok TFloat
  | Str _ -> Ok TString
  | Bool _ -> Ok TBool
  | Var x -> lookup_scheme env x
  | Fun (x, body) ->
    let a = fresh_tv () in
    (match infer ((x, Forall ([], a)) :: env) body with
     | Err m -> Err m
     | Ok b -> Ok (TArrow (a, b)))
  | App (Var f, _) when string_equal f "ms" -> Ok TInt
  | App (f, a) ->
    (match infer env f with
     | Err m -> Err m
     | Ok tf ->
       match infer env a with
       | Err m -> Err m
       | Ok ta ->
         let r = fresh_tv () in
         match unify tf (TArrow (ta, r)) with
         | Err m -> Err m
         | Ok () -> Ok r)
  | Binop (op, a, b) ->
    (match infer env a with
     | Err m -> Err m
     | Ok ta ->
       match infer env b with
       | Err m -> Err m
       | Ok tb ->
         if is_comparison op then
           (match unify ta tb with Err m -> Err m | Ok () -> Ok TBool)
         else begin
           let want = if int_op op then TInt else TFloat in
           match unify ta want with
           | Err m -> Err m
           | Ok () -> match unify tb want with Err m -> Err m | Ok () -> Ok want
         end)
  | If (c, a, b) ->
    (match infer env c with
     | Err m -> Err m
     | Ok tc ->
       match unify tc TBool with
       | Err _ -> Err "the condition of an if must be a bool"
       | Ok () ->
         match infer env a with
         | Err m -> Err m
         | Ok ta ->
           match infer env b with
           | Err m -> Err m
           | Ok tb -> match unify ta tb with Err m -> Err m | Ok () -> Ok ta)
  | Let (recursive, name, bound, body) ->
    let inner =
      if recursive then (name, Forall ([], fresh_tv ())) :: env else env in
    (match infer inner bound with
     | Err m -> Err m
     | Ok tb ->
       let check =
         if recursive then
           (match inner with
            | (_, Forall (_, a)) :: _ -> unify a tb
            | [] -> Ok ())
         else Ok () in
       match check with
       | Err m -> Err m
       | Ok () ->
         let sc = generalize env tb in
         infer ((name, sc) :: env) body)
  | Try (body, name, handler) ->
    (match infer env body with
     | Err m -> Err m
     | Ok tb ->
       let henv = if string_equal name "_" then env
                  else (name, Forall ([], TString)) :: env in
       match infer henv handler with
       | Err m -> Err m
       | Ok th -> match unify tb th with Err m -> Err m | Ok () -> Ok tb)
  | Field (e, f) ->
    (match field_types f with
     | Err m -> Err m
     | Ok (rt, ft) ->
       match infer env e with
       | Err m -> Err m
       | Ok te -> match unify rt te with Err m -> Err m | Ok () -> Ok ft)
  | Prim (_, _, _) -> Err "a primitive call has no type of its own"
  | ExnIs (_, _) -> Ok TBool
  | ExnVal _ -> Ok (TCon ("exn", []))
  | ExnArg _ -> Ok TString
  | Reraise _ -> Ok (fresh_tv ())
  | LetRecs (bs, body) ->
    (* the group is monomorphic while it is being checked, and every body sees every name *)
    let rec fresh l = match l with
      | [] -> []
      | (n, _) :: r -> (n, fresh_tv ()) :: fresh r in
    let tvs = fresh bs in
    let rec extend l e = match l with
      | [] -> e
      | (n, t) :: r -> (n, Forall ([], t)) :: extend r e in
    let inner = extend tvs env in
    let rec tv_of n l = match l with
      | [] -> fresh_tv ()
      | (m, t) :: r -> if string_equal m n then t else tv_of n r in
    let rec go l = match l with
      | [] -> infer inner body
      | (n, b) :: r ->
        (match infer inner b with
         | Err m -> Err m
         | Ok tb -> match unify (tv_of n tvs) tb with Err m -> Err m | Ok () -> go r) in
    go bs
  | Guard (g, b) ->
    (match infer env g with
     | Err m -> Err m
     | Ok tg ->
       match unify tg TBool with
       | Err _ -> Err "a when guard must be a bool"
       | Ok () -> infer env b)
  | ArrLit es ->
    let a = fresh_tv () in
    let rec go l = match l with
      | [] -> Ok (TCon ("array", [a]))
      | e :: r ->
        (match infer env e with
         | Err m -> Err m
         | Ok te -> match unify a te with Err m -> Err m | Ok () -> go r) in
    go es
  | While (c, b) ->
    (match infer env c with
     | Err m -> Err m
     | Ok tc ->
       match unify tc TBool with
       | Err _ -> Err "the condition of a while must be a bool"
       | Ok () -> (match infer env b with Err m -> Err m | Ok _ -> Ok TInt))
  | For (x, lo, hi, _, b) ->
    (match infer env lo with
     | Err m -> Err m
     | Ok tl ->
       match unify tl TInt with
       | Err _ -> Err "the bounds of a for must be ints"
       | Ok () ->
         match infer env hi with
         | Err m -> Err m
         | Ok th ->
           match unify th TInt with
           | Err _ -> Err "the bounds of a for must be ints"
           | Ok () ->
             match infer ((x, Forall ([], TInt)) :: env) b with
             | Err m -> Err m
             | Ok _ -> Ok TInt)
  | SetField (e, f, v) ->
    (match field_types f with
     | Err m -> Err m
     | Ok (rt, ft) ->
       match infer env e with
       | Err m -> Err m
       | Ok te ->
         match unify rt te with
         | Err m -> Err m
         | Ok () ->
           match infer env v with
           | Err m -> Err m
           | Ok tv -> match unify ft tv with Err m -> Err m | Ok () -> Ok TInt)
  | Record fs ->
    (match fs with
     | [] -> Err "a record needs at least one field"
     | (f0, _) :: _ ->
       match field_types f0 with
       | Err m -> Err m
       | Ok (rt, _) ->
         (* every field is checked against the same instance, so the
            parameters agree across them *)
         match infer_fields env fs rt with
         | Err m -> Err m
         | Ok () ->
           match rt with
           | TCon (n, _) ->
             (match find_rec_order !rec_order n with
              | Err m -> Err m
              | Ok want ->
                if all_present want fs then Ok rt
                else Err ("some fields of " ^^ n ^^ " are missing"))
           | _ -> Ok rt)
  | With (base, fs) ->
    (match infer env base with
     | Err m -> Err m
     | Ok rt ->
       match infer_fields env fs rt with Err m -> Err m | Ok () -> Ok rt)
  | Tuple es ->
    (match infer_all env es [] with
     | Err m -> Err m
     | Ok ts -> Ok (TTuple ts))
  (* The rules are spelled REFL, TRANS, MK_COMB, as they are in fusion.ml,
     and the parser reads a capitalised name as a constructor.  One that no
     declaration introduced is taken as an ordinary name instead, so those
     read as the applications they are. *)
  | Con (c, args) when (match find_ctor !constructors c with Err _ -> true | Ok _ -> false)
                       && (match lookup_scheme env c with Ok _ -> true | Err _ -> false) ->
    infer env (apps (Var c) args)
  | Con (c, args) when exn_slot c >= 0 ->
    (* Not_found, Failure "x", ...: a value of type exn *)
    let rec go l = match l with
      | [] -> Ok (TCon ("exn", []))
      | a :: r -> (match infer env a with Err m -> Err m | Ok _ -> go r) in
    go args
  | Con (c, args) ->
    (match ctor_types c with
     | Err m -> Err m
     | Ok (want, result) ->
       let rec go ws es = match ws, es with
         | [], [] -> Ok result
         | w :: wr, e :: er ->
           (match infer env e with
            | Err m -> Err m
            | Ok te ->
              match unify w te with Err m -> Err m | Ok () -> go wr er)
         | _ -> Err (c ^^ " is used with the wrong number of arguments") in
       go want args)
  | Match (scrut, arms) ->
    (match infer env scrut with
     | Err m -> Err m
     | Ok ts ->
       let result = fresh_tv () in
       let rec go l = match l with
         | [] -> Ok result
         | (q, body) :: r ->
           (match infer_pat env q ts with
            | Err m -> Err m
            | Ok env2 ->
              match infer env2 body with
              | Err m -> Err m
              | Ok tb ->
                match unify result tb with Err m -> Err m | Ok () -> go r) in
       go arms)

(* each field against the record type it is being used at *)
and infer_fields env fs rt = match fs with
  | [] -> Ok ()
  | (f, e) :: r ->
    (match field_types f with
     | Err m -> Err m
     | Ok (rt2, ft) ->
       match unify rt rt2 with
       | Err _ -> Err (f ^^ " is not a field of this record")
       | Ok () ->
         match infer env e with
         | Err m -> Err m
         | Ok te ->
           match unify ft te with Err m -> Err m | Ok () -> infer_fields env r rt)

and infer_all env l acc = match l with
  | [] -> Ok (rev_acc acc [])
  | e :: r ->
    (match infer env e with Err m -> Err m | Ok t -> infer_all env r (t :: acc))

(* a pattern against the type it is matched on, giving what it binds *)
and infer_pat env q t = match q with
  | PWild -> Ok env
  | PVar x -> Ok ((x, Forall ([], t)) :: env)
  | PInt _ -> (match unify t TInt with Err m -> Err m | Ok () -> Ok env)
  | PBool _ -> (match unify t TBool with Err m -> Err m | Ok () -> Ok env)
  | PTuple l ->
    let rec fresh_for l = match l with [] -> [] | _ :: r -> fresh_tv () :: fresh_for r in
    let ts = fresh_for l in
    (match unify t (TTuple ts) with
     | Err m -> Err m
     | Ok () -> infer_pats env l ts)
  | PRec fs -> infer_pat_rec env fs t
  | PCon (c, ps) ->
    (match ctor_types c with
     | Err m -> Err m
     | Ok (want, result) ->
       match unify t result with
       | Err m -> Err m
       | Ok () -> infer_pats env ps want)

(* a record pattern may name only some of the fields *)
and infer_pat_rec env fs t = match fs with
  | [] -> Ok env
  | (f, q) :: r ->
    (match field_types f with
     | Err m -> Err m
     | Ok (rt, ft) ->
       match unify t rt with
       | Err _ -> Err (f ^^ " is not a field of this record")
       | Ok () ->
         match infer_pat env q ft with
         | Err m -> Err m
         | Ok env2 -> infer_pat_rec env2 r t)

and infer_pats env ps ts = match ps, ts with
  | [], [] -> Ok env
  | q :: pr, t :: tr ->
    (match infer_pat env q t with Err m -> Err m | Ok env2 -> infer_pats env2 pr tr)
  | _ -> Err "a pattern has the wrong number of arguments"


(* ==== the code generator ====
   Each phrase is compiled into code memory above the program, and entered
   by patching the body of "doorway" below to branch at it.  Top-level
   names live in the globals array, which the machine already lets a
   running program write; locals live on the stack, and a name is looked up
   at compile time rather than at run time, which is where the speed comes
   from.  Nothing is reclaimed: the code pointer only goes up. *)
let code_win = 0x200000
let prog_words_reg = 0x100c

let op_acc = 8
let op_push = 9
let op_pop = 19
let op_constint = 103
let op_stop = 143
let op_assign = 20
let op_offsetint = 127
let op_andint = 115
let op_orint = 116
let op_xorint = 117
let op_lslint = 118
let op_lsrint = 119
let op_addint = 110
let op_subint = 111
let op_mulint = 112
let op_divint = 113
let op_modint = 114
let op_eq = 121
let op_neq = 122
let op_ltint = 123
let op_leint = 124
let op_gtint = 125
let op_geint = 126
let op_branch = 84
let op_branchifnot = 86
let op_closure = 43
let op_apply1 = 33
let op_return = 40
let op_getglobal = 53
let op_grab = 42
let op_apply2 = 34
let op_apply3 = 35
(* four or more arguments: the caller pushes the frame APPLY1..3 make for
   themselves, then APPLY takes the count as an immediate *)
let op_push_retaddr = 31
let op_apply = 32
let op_envacc = 25
let op_restart = 41
let op_appterm = 36
let op_appterm1 = 37
let op_appterm2 = 38
let op_appterm3 = 39
(* 117..119 are XORINT, LSLINT, LSRINT: getting these wrong emits a shift
   where a trap frame belongs, and the machine halts on the first raise *)
let op_pushtrap = 89
let op_poptrap = 90
let op_c_call1 = 93
let op_c_call2 = 94
(* the float primitives, at their indices in this program's table *)
let prim_add_float = 0x003
let prim_sub_float = 0x166
let prim_mul_float = 0x118
let prim_div_float = 0x054
let prim_float_of_int = 0x077
let prim_int_of_float = 0x0e1
let prim_sqrt_float = 0x157
let prim_abs_float = 0x000
let prim_neg_float = 0x12f
let op_setglobal = 57


let op_switch = 87
let op_getfield = 71
let op_setfield = 77
let op_makeblock = 62
let op_makeblock1 = 63
let op_makeblock2 = 64
let op_makeblock3 = 65

(* How a constructor is represented: a constant one is an integer, counted
   among the constant constructors of its type; one with arguments is a
   block whose tag counts among those.  SWITCH wants both totals. *)
let rec ctor_arity c = match find_ctor !constructors c with
  | Err _ -> 0 - 1
  | Ok (_, _, args) -> let rec n l = match l with [] -> 0 | _ :: r -> 1 + n r in n args

let rec find_order l t = match l with
  | [] -> Err ("unknown type " ^^ t)
  | (n, cs) :: r -> if string_equal n t then Ok cs else find_order r t

(* nconsts, nblocks, and this constructor's index within its own kind *)
let ctor_layout c = match find_ctor !constructors c with
  | Err m -> Err m
  | Ok (tname, _, _) ->
    match find_order !type_ctors tname with
    | Err m -> Err m
    | Ok cs ->
      let nc = ref 0 and nb = ref 0 and mine = ref (0 - 1) in
      let rec go l = match l with
        | [] -> ()
        | x :: r ->
          let a = ctor_arity x in
          (if string_equal x c then mine := (if a = 0 then !nc else !nb));
          (if a = 0 then nc := !nc + 1 else nb := !nb + 1);
          go r in
      go cs;
      if !mine < 0 then Err ("unknown constructor " ^^ c)
      else Ok (!nc, !nb, !mine, ctor_arity c)

(* ---- images ----
   Compiling for a chain load rather than for this session: the code goes
   into a file on the RAM disk, in the format of tools/mkvmimage.py, instead of
   the code RAM, and nothing is run.  While img_mode is set, code_wr and code_rd
   address the image: word w is the four bytes at img_at + 4 * w.  The disk is
   at 0x100000 (bytes), and a 32-bit word is written a byte at a time since an
   int here has only 31 bits. *)
let img_mode = ref false
let quiet = ref false          (* a phrase run at start-up says nothing: predefine *)
let img_at = ref 0

(* An image can also be built straight into a file on an NFS server (img_dev 1; the output channel opened on the name has created
   it).  The code is the long part, and it is written in order, patched only near its end -- except words 0 and 1, the branch to main,
   which are patched last.  So: words 0..255 are kept in iw_first until the end; the rest go through a ring of recent words (in the
   free part of the RAM disk, not committed to any file) and an older piece of 256 words is sent to the server, 1 KiB at a time, when
   the ring is wanted for newer ones.  The heap and globals sections come after the code and are small: they are built in iw_tail and
   sent at the end, and the header in iw_hdr.  The CRC is taken by reading the code back from the server once, after it is all there. *)
let img_dev = ref 0
let iw_ring = ref 0                  (* the ring's size in words, a multiple of 256 *)
let iw_base = ref 0                  (* its I/O address, in the RAM disk *)
let iw_heap = ref (create_bytes 0)   (* or, with no RAM disk, the ring itself, in the heap *)
let iw_hon = ref false
let iw_flushed = ref 256             (* code words below this are on the server (0..255 wait in iw_first) *)
let iw_hw = ref 0                    (* one past the highest code word written *)
let iw_first = create_bytes 1024
let iw_hdr = create_bytes 32
let iw_tail = ref (create_bytes 0)
let iw_tail_cap = ref 0
let iw_tail_base = ref 0             (* the offset in the file where iw_tail starts: after the code *)
let img_send_hook = ref (fun (_off : int) (_n : int) (_get : int -> int) -> ())   (* file offset, length, byte i of it *)
let img_crc_hook = ref (fun (_from : int) (_len : int) (crc : int) -> crc)

let img_put4 off b0 b1 b2 b3 =
  if !img_dev = 0 then begin
    io_write (0x100000 + off) b0; io_write (0x100000 + off + 1) b1;
    io_write (0x100000 + off + 2) b2; io_write (0x100000 + off + 3) b3
  end else if off < 32 then begin
    bytes_set iw_hdr off (char_of_int b0); bytes_set iw_hdr (off + 1) (char_of_int b1);
    bytes_set iw_hdr (off + 2) (char_of_int b2); bytes_set iw_hdr (off + 3) (char_of_int b3)
  end else begin
    let t = off - !iw_tail_base in
    (if t + 4 > !iw_tail_cap then begin
       let cap = ref (if !iw_tail_cap = 0 then 16384 else !iw_tail_cap) in
       while t + 4 > !cap do cap := 2 * !cap done;
       let nb = create_bytes !cap in
       for k = 0 to !iw_tail_cap - 1 do bytes_set nb k (bytes_get !iw_tail k) done;
       iw_tail := nb; iw_tail_cap := !cap
     end);
    bytes_set !iw_tail t (char_of_int b0); bytes_set !iw_tail (t + 1) (char_of_int b1);
    bytes_set !iw_tail (t + 2) (char_of_int b2); bytes_set !iw_tail (t + 3) (char_of_int b3)
  end

(* a word as the VM would hold it: two's complement in 32 bits *)
let img_wr32 off v =
  img_put4 off (v land 0xFF) ((v lsr 8) land 0xFF) ((v lsr 16) land 0xFF)
    (((v lsr 24) land 0x7F) lor (if v < 0 then 0x80 else 0))

let iw_slot w = (if !iw_hon then 0 else !iw_base) + 4 * (w mod !iw_ring)
let iw_b (a : int) = if !iw_hon then int_of_char (bytes_get !iw_heap a) else io_read a
let iw_setb (a : int) (v : int) = if !iw_hon then bytes_set !iw_heap a (char_of_int v) else io_write a v

(* send the oldest piece in the ring: 256 words from iw_flushed *)
let iw_send_piece () =
  let w0 = !iw_flushed in
  let a = iw_slot w0 in
  (!img_send_hook) (32 + 4 * w0) 1024 (fun (i : int) -> iw_b (a + i));
  iw_flushed := w0 + 256

let iw_rd w =
  if w < 256 then
    int_of_char (bytes_get iw_first (4 * w)) lor (int_of_char (bytes_get iw_first (4 * w + 1)) lsl 8)
    lor (int_of_char (bytes_get iw_first (4 * w + 2)) lsl 16)
  else if w < !iw_flushed then begin puts "image: a patch reaches back past the window"; newline (); 0 end
  else begin
    let a = iw_slot w in
    iw_b a lor (iw_b (a + 1) lsl 8) lor (iw_b (a + 2) lsl 16)
  end

let iw_wr w v =
  let b0 = v land 0xFF and b1 = (v lsr 8) land 0xFF and b2 = (v lsr 16) land 0xFF
  and b3 = ((v lsr 24) land 0x7F) lor (if v < 0 then 0x80 else 0) in
  if w < 256 then begin
    bytes_set iw_first (4 * w) (char_of_int b0); bytes_set iw_first (4 * w + 1) (char_of_int b1);
    bytes_set iw_first (4 * w + 2) (char_of_int b2); bytes_set iw_first (4 * w + 3) (char_of_int b3)
  end else begin
    while w >= !iw_flushed + !iw_ring do iw_send_piece () done;
    let a = iw_slot w in
    iw_setb a b0; iw_setb (a + 1) b1; iw_setb (a + 2) b2; iw_setb (a + 3) b3;
    if w + 1 > !iw_hw then iw_hw := w + 1
  end

let code_rd w =
  if !img_mode && !img_dev <> 0 then iw_rd w
  else if !img_mode then begin
    let a = 0x100000 + !img_at + 32 + w * 4 in
    io_read a lor (io_read (a + 1) lsl 8) lor (io_read (a + 2) lsl 16)
  end else begin
    let a = code_win + w * 4 in
    io_read a lor (io_read (a + 1) lsl 8) lor (io_read (a + 2) lsl 16)
  end

let code_wr w v =
  if !img_mode && !img_dev <> 0 then iw_wr w v
  else if !img_mode then img_wr32 (!img_at + 32 + w * 4) v
  else begin
    let a = code_win + w * 4 in
    io_write a (v land 0xFF);
    io_write (a + 1) ((v lsr 8) land 0xFF);
    io_write (a + 2) ((v lsr 16) land 0xFF);
    io_write (a + 3) (((v lsr 24) land 0x7F) lor (if v < 0 then 0x80 else 0))
  end

(* where the next phrase goes, and the first free global slot *)
(* Set at startup from prog_words, which says where this program's own code
   ends.  It used to be a constant kept above that by hand, which is a
   footgun: let the program outgrow it and the first phrase compiled lands
   on top of the compiler. *)
let cp = ref 0
(* The globals array is 1 << GLOBALS_AW words and GLOBALS_AW is 12, so
   slot numbers are twelve bits wide: 4096 truncated to twelve bits is 0,
   and a compiler that started numbering there quietly wrote its
   definitions over the running program's own globals from slot 0 up.  The
   symptom was a parse that failed or not depending on how many phrases had
   been compiled before it, which reads like anything but a numbering bug.
   Start above what an image uses -- comp itself has some 530 -- and refuse
   rather than wrap at the top. *)
(* ---- externals ----
   external name : type = "primitive" makes the primitive a name.  What is kept
   for it is (kind, code, arity): kind 0 is no code at all (%identity), 1 is one
   opcode, 2 is a C call and code is the VM's number for the primitive.  The
   operators, ref, ! and := are the compiler's own and need no declaration, and
   neither do the float functions it already has; "" is how an operator
   comes back from parse_external.  The numbers are positions in the VM's
   primitive table (ocamlrun -p, then vm_io_read and vm_io_write). *)
let prim_table = [
  ("%identity", (0, 0, 1));
  ("%bytes_to_string", (0, 0, 1));
  ("%boolnot", (1, 88, 1));
  ("%raise", (1, 91, 1));
  ("%bytes_unsafe_get", (1, 82, 2));
  ("%bytes_unsafe_set", (1, 83, 3));
  ("%string_length", (2, 278, 1));
  ("%string_safe_get", (2, 347, 2));
  ("%array_length", (1, 79, 1));
  ("caml_make_vect", (2, 241, 2));
  ("%array_safe_get", (2, 13, 2));
  ("%array_safe_set", (2, 15, 3));
  ("caml_create_bytes", (2, 82, 1));
  ("caml_string_equal", (2, 346, 2));
  ("vm_io_read", (2, 403, 1));
  ("vm_io_write", (2, 404, 2));
  ("caml_lt_float", (2, 238, 2));
  ("caml_le_float", (2, 230, 2));
  ("caml_eq_float", (2, 104, 2))]

let rec find_ext x l = match l with
  | [] -> None
  | (n, d) :: r -> if string_equal n x then Some d else find_ext x r

let prim_desc p = find_ext p prim_table

let externals : (string * (int * int * int)) list ref = ref []

(* the variables the closure just compiled captured, in field order from 2: what let rec patches *)
let last_caps : string list ref = ref []

let rec tyvars_of te acc = match te with
  | TEVar v -> if mem_name v acc then acc else v :: acc
  | TECon (_, l) -> tyvars_list l acc
  | TEArrow (a, b) -> tyvars_of b (tyvars_of a acc)
  | TETuple l -> tyvars_list l acc
and tyvars_list l acc = match l with [] -> acc | t :: r -> tyvars_list r (tyvars_of t acc)

(* The globals array has 8192 slots (GLOBALS_AW 13).  The running program's own globals are the first of them -- ocamlc's build of this file
   has about 560, this file compiled by itself over 1100 and growing -- and the session's builtins, definitions and literals come after.
   They used to start at 1024, which the self-compiled image outgrew: its literals (the prompt "# " among them) were overwritten by the
   first builtin's argument.  2048 leaves a margin; the proper fix is for the core to say how many the running image has (TODO). *)
let globals_max = 8192
let next_global = ref 2048
let doorway = ref (0 - 1)

(* ---- the emitter ----
   Code is written a word at a time, and what makes it small is done here, once, not at each of
   the places that emit: emit knows how many operand words each opcode takes, so it can tell when an
   instruction is complete and
     - use the one-word form where there is one (ACC0-7, ENVACC1-4, CONST0-3, GETFIELD0-3, SETFIELD0-3);
     - fold a PUSH into the instruction before it (PUSHACC, PUSHCONST, PUSHGETGLOBAL, PUSHENVACC);
     - add two POPs together, and fold POP k into a RETURN that follows it.
   Nothing is merged across a place a branch may land: here () is how the code asks where it is,
   so it marks the place, and a merge that would take an instruction away from under it is not done. *)
let em_last = ref (0 - 1)         (* where the latest instruction starts *)
let em_op = ref 0                 (* its opcode, as it is now (a merge changes it) *)
let em_pend = ref 0               (* operand words still to come *)
let em_nth = ref 0                (* operands so far *)
let em_prev = ref (0 - 1)         (* the instruction before that, and its opcode *)
let em_prev_op = ref 0
let em_barrier = ref (0 - 1)
let em_ret_add = ref 0

let em_reset () =
  em_last := 0 - 1; em_op := 0; em_pend := 0; em_nth := 0; em_prev := 0 - 1; em_prev_op := 0;
  em_barrier := 0 - 1; em_ret_add := 0

(* operand words after the opcode: 0 for nearly everything *)
let nops op =
  if op = 36 || op = 43 || op = 55 || op = 56 || op = 62 || op = 98 then 2
  else if op = 8 || op = 18 || op = 19 || op = 20 || op = 25 || op = 30 || op = 31 || op = 32
          || (op >= 37 && op <= 40) || op = 42 || op = 53 || op = 54 || op = 57 || op = 59 || op = 61
          || (op >= 63 && op <= 65) || op = 71 || op = 77 || op = 84 || op = 85 || op = 86 || op = 87
          || op = 89 || (op >= 93 && op <= 97) || op = 103 || op = 108 || op = 127 || op = 128 then 1
  else 0

(* the opcode that is this one followed by PUSH, or -1 *)
let pushed_form op =
  if op >= 0 && op <= 7 then op + 10
  else if op = 8 then 18
  else if op >= 21 && op <= 24 then op + 5
  else if op = 25 then 30
  else if op = 53 then 54
  else if op >= 99 && op <= 102 then op + 5
  else if op = 103 then 108
  else 0 - 1

(* PUSH followed by a load is one instruction: PUSHACC n is PUSH then ACC n, which is what the
   code is doing whenever it has pushed an operand and goes on to fetch the next *)
let em_fuse () =
  let f = pushed_form !em_op in
  let q = !em_last in
  if f >= 0 && !em_prev >= 0 && !em_prev_op = 9 && !em_prev + 1 = q && !em_barrier <> q then begin
    let p = !em_prev in
    let has_operand = !em_op = 8 || !em_op = 25 || !em_op = 53 || !em_op = 103 in
    (if has_operand then code_wr (p + 1) (code_rd (q + 1)));
    code_wr p f;
    cp := p + (if has_operand then 2 else 1);
    em_last := p; em_op := f; em_prev := 0 - 1; em_prev_op := 0
  end

let em_done () =
  let q = !em_last in
  let op = !em_op in
  if op = 8 then begin
    let n = code_rd (q + 1) in
    (if n < 8 then begin code_wr q n; cp := q + 1; em_op := n end);
    em_fuse ()
  end
  else if op = 25 then begin
    let n = code_rd (q + 1) in
    (if n >= 1 && n <= 4 then begin code_wr q (20 + n); cp := q + 1; em_op := 20 + n end);
    em_fuse ()
  end
  else if op = 103 then begin
    let n = code_rd (q + 1) in
    (if n >= 0 && n <= 3 then begin code_wr q (99 + n); cp := q + 1; em_op := 99 + n end);
    em_fuse ()
  end
  else if op = 53 then em_fuse ()
  else if op >= 0 && op <= 7 then em_fuse ()
  else if op = 71 then begin
    let n = code_rd (q + 1) in
    if n >= 0 && n <= 3 then begin code_wr q (67 + n); cp := q + 1; em_op := 67 + n end
  end
  else if op = 77 then begin
    let n = code_rd (q + 1) in
    if n >= 0 && n <= 3 then begin code_wr q (73 + n); cp := q + 1; em_op := 73 + n end
  end
  else if op = 19 then begin
    (* POP j then POP k is POP (j + k) *)
    if !em_prev_op = 19 && !em_prev >= 0 && !em_prev + 2 = q && !em_barrier <> q then begin
      code_wr (!em_prev + 1) (code_rd (!em_prev + 1) + code_rd (q + 1));
      cp := q; em_last := !em_prev; em_prev := 0 - 1; em_prev_op := 0
    end
  end
  else if op = 40 && !em_ret_add > 0 then begin
    code_wr (q + 1) (code_rd (q + 1) + !em_ret_add);
    em_ret_add := 0
  end

let emit w =
  if !em_pend > 0 then begin
    code_wr !cp w; cp := !cp + 1;
    em_nth := !em_nth + 1;
    (if !em_op = 87 && !em_nth = 1 then em_pend := (w land 0xFFFF) + (w lsr 16)
     else em_pend := !em_pend - 1);
    if !em_pend = 0 then em_done ()
  end
  else begin
    (* POP k just before a RETURN n is RETURN (n + k) *)
    (if w = 40 && !em_op = 19 && !em_last >= 0 && !em_barrier <> !cp && !em_last + 2 = !cp then begin
       em_ret_add := code_rd (!em_last + 1);
       cp := !em_last;
       em_last := !em_prev; em_op := !em_prev_op; em_prev := 0 - 1; em_prev_op := 0
     end);
    code_wr !cp w;
    em_prev := !em_last; em_prev_op := !em_op;
    em_last := !cp; em_op := w; cp := !cp + 1;
    em_pend := nops w; em_nth := 0;
    if !em_pend = 0 then em_done ()
  end
let here () = em_barrier := !cp; !cp

(* raise Match_failure: the exception value is a block of the predefined constructor (global 7) and its
   argument, which is the location in OCaml and here is 0 *)
let emit_match_failure () =
  emit 103; emit 0; emit 9;            (* CONSTINT 0; PUSH *)
  emit 53; emit 7;                     (* GETGLOBAL 7 *)
  emit 64; emit 0;                     (* MAKEBLOCK2, tag 0 *)
  emit 91                              (* RAISE *)

(* a branch's operand is relative to itself *)
let patch_branch at target = code_wr at (target - at)

(* the doorway: its body is one constant, which is what makes it findable,
   and a branch written over that constant is how a phrase is entered.  The constant is followed
   by RETURN: in an image the global that holds the marker has the same CONSTINT, followed by
   something else. *)
let marker = 0x5EED5E
let dispatch (_x : int) = 0x5EED5E

let find_doorway () =
  (* the program's own code is all there is to search, and its length is
     now something the machine will say *)
  let last = io_read prog_words_reg in
  cp := last;
  let p = ref 1 and f = ref (0 - 1) in
  while !f < 0 && !p < last do
    if code_rd !p = marker && code_rd (!p - 1) = op_constint && code_rd (!p + 1) = op_return then f := !p - 1;
    p := !p + 1
  done;
  doorway := !f;
  !f >= 0

(* ---- the compile-time environment ----
   A list of the names on the stack, innermost first; a temporary pushed
   between them is "".  The index of a name in that list is its ACC. *)
let globals : (string * int) list ref = ref []

let rec glob_slot l x = match l with
  | [] -> 0 - 1
  | (n, k) :: r -> if string_equal n x then k else glob_slot r x

let rec stack_idx l x i = match l with
  | [] -> 0 - 1
  | n :: r -> if string_equal n x then i else stack_idx r x (i + 1)

let comp_err = ref ""
let dump_code = ref false
(* unparseable, so it cannot collide with a name from the source *)
let scrut_name = " scrut"
(* what a closure being compiled has captured, in field order; saved and
   restored around each function so that nesting works *)
let cap : string list ref = ref []
(* closure bodies not yet emitted: the CLOSURE operand to patch, the parameters, the body and what
   it captures.  They go after the code that made them, so nothing has to branch over them. *)
let pending_bodies : (int * (string list * expr * string list)) list ref = ref []
(* a literal's global slot, so the same text is installed once *)
let literals : (string * int) list ref = ref []
(* boxed, so a float literal is installed the same way a string is *)
let float_lits : (float * int) list ref = ref []

(* the names an expression uses that it does not itself bind *)
let rec free_in e bound acc = match e with
  | Int _ -> acc
  | Float _ -> acc
  | Str _ -> acc
  | Bool _ -> acc
  | Var x -> if mem_str x bound then acc else (if mem_str x acc then acc else x :: acc)
  | Binop (_, a, b) -> free_in b bound (free_in a bound acc)
  | If (c, a, b) -> free_in b bound (free_in a bound (free_in c bound acc))
  | Let (r, x, bnd, body) ->
    let acc = free_in bnd (if r then x :: bound else bound) acc in
    free_in body (x :: bound) acc
  | Fun (x, b) -> free_in b (x :: bound) acc
  | App (f, a) -> free_in a bound (free_in f bound acc)
  | Con (_, l) -> free_in_list l bound acc
  | Tuple l -> free_in_list l bound acc
  | Match (sc, arms) ->
    let acc = free_in sc bound acc in
    let rec go l a = match l with
      | [] -> a
      | (pat, body) :: r -> go r (free_in body (pat_vars pat bound) a) in
    go arms acc
  | Try (b, n, h) -> free_in h (n :: bound) (free_in b bound acc)
  | Record fs -> free_in_fields fs bound acc
  | With (b, fs) -> free_in_fields fs bound (free_in b bound acc)
  | Field (b, _) -> free_in b bound acc
  | SetField (b, _, v) -> free_in v bound (free_in b bound acc)
  | Prim (_, _, l) -> free_in_list l bound acc
  | While (c, b) -> free_in b bound (free_in c bound acc)
  | ArrLit l -> free_in_list l bound acc
  | Guard (g, b) -> free_in b bound (free_in g bound acc)
  | ExnVal _ -> acc
  | ExnIs (_, e1) -> free_in e1 bound acc
  | ExnArg e1 -> free_in e1 bound acc
  | Reraise e1 -> free_in e1 bound acc
  | LetRecs (bs, body) ->
    let rec names l = match l with [] -> bound | (n, _) :: r -> n :: names r in
    let b2 = names bs in
    let rec each l a = match l with [] -> a | (_, e1) :: r -> each r (free_in e1 b2 a) in
    free_in body b2 (each bs acc)
  | For (x, lo, hi, _, b) -> free_in b (x :: bound) (free_in hi bound (free_in lo bound acc))
and free_in_list l bound acc = match l with
  | [] -> acc
  | x :: r -> free_in_list r bound (free_in x bound acc)
and free_in_fields l bound acc = match l with
  | [] -> acc
  | (_, x) :: r -> free_in_fields r bound (free_in x bound acc)
and pat_vars pat bound = match pat with
  | PVar x -> x :: bound
  | PTuple l -> pat_vars_list l bound
  | PCon (_, l) -> pat_vars_list l bound
  | PRec l -> let rec go m b = match m with
                | [] -> b
                | (_, q) :: r -> go r (pat_vars q b) in go l bound
  | _ -> bound
and pat_vars_list l bound = match l with
  | [] -> bound
  | q :: r -> pat_vars_list r (pat_vars q bound)

and mem_str x l = match l with
  | [] -> false
  | y :: r -> string_equal x y || mem_str x r

(* every literal in an expression, so each can be given a slot before the
   phrase that uses it is compiled *)
let rec strs_in e acc = match e with
  | Str t -> if mem_str t acc then acc else t :: acc
  | Binop (_, a, b) -> strs_in b (strs_in a acc)
  | If (c, a, b) -> strs_in b (strs_in a (strs_in c acc))
  | Let (_, _, bnd, body) -> strs_in body (strs_in bnd acc)
  | Fun (_, b) -> strs_in b acc
  | App (f, a) -> strs_in a (strs_in f acc)
  | Con (_, l) -> strs_in_list l acc
  | Tuple l -> strs_in_list l acc
  | Match (sc, arms) ->
    let rec go l a = match l with [] -> a | (_, b) :: r -> go r (strs_in b a) in
    go arms (strs_in sc acc)
  | Try (b, _, h) -> strs_in h (strs_in b acc)
  | Record fs -> strs_in_fields fs acc
  | With (b, fs) -> strs_in_fields fs (strs_in b acc)
  | Field (b, _) -> strs_in b acc
  | SetField (b, _, v) -> strs_in v (strs_in b acc)
  | Prim (_, _, l) -> strs_in_list l acc
  | While (c, b) -> strs_in b (strs_in c acc)
  | ArrLit l -> strs_in_list l acc
  | Guard (g, b) -> strs_in b (strs_in g acc)
  | ExnVal _ -> acc
  | ExnIs (_, e1) -> strs_in e1 acc
  | ExnArg e1 -> strs_in e1 acc
  | Reraise e1 -> strs_in e1 acc
  | LetRecs (bs, body) ->
    let rec each l a = match l with [] -> a | (_, e1) :: r -> each r (strs_in e1 a) in
    strs_in body (each bs acc)
  | For (_, lo, hi, _, b) -> strs_in b (strs_in hi (strs_in lo acc))
  | _ -> acc
and strs_in_list l acc = match l with
  | [] -> acc
  | x :: r -> strs_in_list r (strs_in x acc)
and strs_in_fields l acc = match l with
  | [] -> acc
  | (_, x) :: r -> strs_in_fields r (strs_in x acc)

let rec field_index l f i = match l with
  | [] -> 0 - 1
  | n :: r -> if string_equal n f then i else field_index r f (i + 1)

let rec_type_of_field f = match find_field !fields f with
  | Ok (tname, _, _) -> tname
  | Err _ -> ""

let rec_field_names tname = match find_rec_order !rec_order tname with
  | Ok fs -> fs
  | Err _ -> []

let rec assoc_expr l f = match l with
  | [] -> Err ("missing field " ^^ f)
  | (n, e) :: r -> if string_equal n f then Ok e else assoc_expr r f

(* A float is boxed, so a comparison of two of them compares pointers if it
   is compiled as an integer one.  The operators are shared with the
   integers, and nothing here carries a type, so the obvious cases are
   refused rather than quietly answered wrongly. *)
let rec looks_float e = match e with
  | Float _ -> true
  | Binop (op, _, _) ->
    string_equal op "+." || string_equal op "-."
    || string_equal op "*." || string_equal op "/."
  | App (Var f, _) ->
    string_equal f "float_of_int" || string_equal f "sqrt"
    || string_equal f "abs_float"
  | Let (_, _, _, b) -> looks_float b
  | If (_, a, _) -> looks_float a
  | _ -> false

let rec lit_slot l t = match l with
  | [] -> 0 - 1
  | (u, k) :: r -> if string_equal u t then k else lit_slot r t

let rec flit_slot l (t : float) = match l with
  | [] -> 0 - 1
  | (u, k) :: r -> if flt_eq u t then k else flit_slot r t

let rec floats_in e acc = match e with
  | Float f -> f :: acc
  | Binop (_, a, b) -> floats_in b (floats_in a acc)
  | If (c, a, b) -> floats_in b (floats_in a (floats_in c acc))
  | Let (_, _, bnd, body) -> floats_in body (floats_in bnd acc)
  | Fun (_, b) -> floats_in b acc
  | App (f, a) -> floats_in a (floats_in f acc)
  | Con (_, l) -> floats_in_list l acc
  | Tuple l -> floats_in_list l acc
  | Match (sc, arms) ->
    let rec go l a = match l with [] -> a | (_, b) :: r -> go r (floats_in b a) in
    go arms (floats_in sc acc)
  | Try (b, _, h) -> floats_in h (floats_in b acc)
  | Record fs -> floats_in_fields fs acc
  | With (b, fs) -> floats_in_fields fs (floats_in b acc)
  | Field (b, _) -> floats_in b acc
  | SetField (b, _, v) -> floats_in v (floats_in b acc)
  | Prim (_, _, l) -> floats_in_list l acc
  | While (c, b) -> floats_in b (floats_in c acc)
  | ArrLit l -> floats_in_list l acc
  | Guard (g, b) -> floats_in b (floats_in g acc)
  | ExnVal _ -> acc
  | ExnIs (_, e1) -> floats_in e1 acc
  | ExnArg e1 -> floats_in e1 acc
  | Reraise e1 -> floats_in e1 acc
  | LetRecs (bs, body) ->
    let rec each l a = match l with [] -> a | (_, e1) :: r -> each r (floats_in e1 a) in
    floats_in body (each bs acc)
  | For (_, lo, hi, _, b) -> floats_in b (floats_in hi (floats_in lo acc))
  | _ -> acc
and floats_in_list l acc = match l with
  | [] -> acc
  | x :: r -> floats_in_list r (floats_in x acc)
and floats_in_fields l acc = match l with
  | [] -> acc
  | (_, x) :: r -> floats_in_fields r (floats_in x acc)

let float_prim1 f =
  if string_equal f "float_of_int" then prim_float_of_int
  else if string_equal f "int_of_float" then prim_int_of_float
  else if string_equal f "sqrt" then prim_sqrt_float
  else if string_equal f "abs_float" then prim_abs_float
  else 0 - 1

(* Tail position.  tail_now is set by the code that is about to compile an expression whose value is the function's result, and read
   (and cleared) at the entry of comp, comp_match and comp_letrecs: a call there is made with APPTERM, which reuses the caller's frame,
   instead of APPLY followed by RETURN.  Only the constructs whose child is in tail position pass it on (if, let, let rec, the arms of a
   match); a try body, an argument, a condition and the rest compile with it clear. *)
let tail_now = ref false

let rec comp env e =
  let t = !tail_now in
  tail_now := false;
  match e with
  | Int n -> emit op_constint; emit n; true
  | Bool b -> emit op_constint; emit (if b then 1 else 0); true
  | Float f ->
    let k = flit_slot !float_lits f in
    if k >= 0 then begin emit op_getglobal; emit k; true end
    else begin comp_err := "this float has no slot"; false end
  | Str t ->
    let k = lit_slot !literals t in
    if k >= 0 then begin emit op_getglobal; emit k; true end
    else begin comp_err := "this literal has no slot"; false end
  | Var x ->
    let i = stack_idx env x 0 in
    if i >= 0 then begin emit op_acc; emit i; true end
    else begin
      let c = stack_idx !cap x 0 in
      if c >= 0 then begin emit op_envacc; emit (2 + c); true end
      else begin
        let g = glob_slot !globals x in
        if g >= 0 then begin emit op_getglobal; emit g; true end
        else match find_ext x !externals with
          | Some (k, c, n) ->
            (* a primitive used as a value: a closure around it *)
            let names = ["_p1"; "_p2"; "_p3"] in
            let rec take l m = if m = 0 then [] else (match l with [] -> [] | a :: r -> a :: take r (m - 1)) in
            let ps = take names n in
            let rec vars l = match l with [] -> [] | a :: r -> Var a :: vars r in
            let rec wrap l body = match l with [] -> body | a :: r -> Fun (a, wrap r body) in
            comp env (wrap ps (Prim (k, c, vars ps)))
          | None -> begin comp_err := "unbound " ^^ x; false end
      end
    end
  | Binop (op, a, b) -> comp_binop env op a b
  | If (c, a, b) ->
    if not_b (comp env c) then false
    else begin
      emit op_branchifnot; let p1 = here () in emit 0;
      if not_b (tail_now := t; comp env a) then false
      else begin
        emit op_branch; let p2 = here () in emit 0;
        patch_branch p1 (here ());
        if not_b (tail_now := t; comp env b) then false
        else begin patch_branch p2 (here ()); true end
      end
    end
  | Let (true, x, bound, body) -> tail_now := t; comp env (LetRecs ([(x, bound)], body))
  | LetRecs (bs, body) -> tail_now := t; comp_letrecs env bs body
  | Let (_, x, bound, body) ->
    if not_b (comp env bound) then false
    else begin
      emit op_push;
      if not_b (tail_now := t; comp (x :: env) body) then false
      else begin emit op_pop; emit 1; true end
    end
  | Fun (_, _) ->
    (* fun x y -> e is one function of two arguments, not two of one: GRAB
       takes them together, so the inner one has nothing to capture.  Its
       names are its arguments or globals, and the closure has no fields. *)
    let rec params t acc = match t with
      | Fun (x, b) -> params b (x :: acc)
      | _ -> (rev_acc acc [], t) in
    let (ps, body) = params e [] in
    let rec count l = match l with [] -> 0 | _ :: r -> 1 + count r in
    (* whatever the body uses from out here has to travel with it; a global
       is reachable from anywhere and so is left alone *)
    let fv = free_in body ps [] in
    let rec keep l acc = match l with
      | [] -> acc
      | x :: r ->
        if stack_idx env x 0 >= 0 || stack_idx !cap x 0 >= 0 then keep r (x :: acc)
        else keep r acc in
    let caps = keep fv [] in
    let nc = count caps in
    (* field 2 comes from the accumulator and the rest from the stack, so
       they go on last-first, as a block's do *)
    let rec tl l = match l with [] -> [] | _ :: r -> r in
    let pushed = rev_acc (tl caps) [] in
    let e2 = ref env and ok = ref true in
    let rec push l = match l with
      | [] -> ()
      | x :: r ->
        if !ok then begin
          if not_b (comp !e2 (Var x)) then ok := false
          else begin emit op_push; e2 := "" :: !e2; push r end
        end in
    push pushed;
    (if !ok && nc > 0 then
       match caps with
       | first :: _ -> if not_b (comp !e2 (Var first)) then ok := false
       | [] -> ());
    if not_b !ok then false
    else begin
      emit op_closure; emit nc;
      let p = here () in emit 0;
      pending_bodies := (p, (ps, body, caps)) :: !pending_bodies;
      last_caps := caps;
      true
    end
  | Prim (k, c, args) -> comp_prim env k c args
  | App (_, _) when ext_arity env e >= 0 ->
    let rec spine t acc = match t with
      | App (f, a) -> spine f (a :: acc)
      | _ -> (t, acc) in
    let (f, args) = spine e [] in
    let n = ext_arity env e in
    let (k, c) = (match f with
      | Var x -> (match find_ext x !externals with Some (k, c, _) -> (k, c) | None -> (0, 0))
      | _ -> (0, 0)) in
    let rec split l m acc = if m = 0 then (rev_acc acc [], l) else
      (match l with [] -> (rev_acc acc [], []) | a :: r -> split r (m - 1) (a :: acc)) in
    let (first, rest) = split args n [] in
    comp env (apps (Prim (k, c, first)) rest)
  | App (Var f, a) when float_prim1 f >= 0 ->
    if not_b (comp env a) then false
    else begin emit op_c_call1; emit (float_prim1 f); true end
  | App (_, _) ->
    let rec spine t acc = match t with
      | App (f, a) -> spine f (a :: acc)
      | _ -> (t, acc) in
    let (f, args) = spine e [] in
    let rec count l = match l with [] -> 0 | _ :: r -> 1 + count r in
    let n = count args in
    (* APPLY1..3 build their own return frame; beyond that PUSH_RETADDR
       has to put one there first, and it is three words, so the
       compile-time stack grows by three as well or every local under it
       is read from the wrong slot. *)
    let big = n > 3 && not_b t in
    let ra = ref 0 in
    let e2 = ref env and ok = ref true in
    if big then begin
      emit op_push_retaddr; ra := here (); emit 0;
      e2 := "" :: "" :: "" :: !e2
    end;
    let rec push l = match l with
      | [] -> ()
      | x :: r ->
        if !ok then begin
          if not_b (comp !e2 x) then ok := false
          else begin emit op_push; e2 := "" :: !e2; push r end
        end in
    push (rev_acc args []);
    if not_b !ok then false
    else if not_b (comp !e2 f) then false
    else begin
      (if t then begin
         (* a tail call: the n arguments just pushed replace the whole frame (slots counts it, them included) *)
         let rec depth l = match l with [] -> 0 | _ :: r -> 1 + depth r in
         let slots = depth !e2 in
         if n = 1 then begin emit op_appterm1; emit slots end
         else if n = 2 then begin emit op_appterm2; emit slots end
         else if n = 3 then begin emit op_appterm3; emit slots end
         else begin emit op_appterm; emit n; emit slots end
       end
       else if n = 1 then emit op_apply1
       else if n = 2 then emit op_apply2
       else if n = 3 then emit op_apply3
       else begin emit op_apply; emit n end);
      if big then patch_branch !ra (here ());
      true
    end
  | Con (c, args) when exn_slot c >= 0 ->
    (* a predefined exception: its global, or a block of that and the argument *)
    (match args with
     | [] -> emit op_getglobal; emit (exn_slot c); true
     | _ -> comp_block env 0 (ExnVal c :: args))
  | ExnVal c -> emit op_getglobal; emit (exn_slot c); true
  | Con (c, args) -> comp_con env c args
  | Tuple es -> comp_block env 0 es
  | ArrLit [] -> emit 58; true          (* ATOM0: the empty block *)
  | ArrLit es -> comp_block env 0 es
  | Match (scrut, arms) -> tail_now := t; comp_match env scrut arms
  | Field (b, f) ->
    let idx = field_index (rec_field_names (rec_type_of_field f)) f 0 in
    if idx < 0 then begin comp_err := "unknown field " ^^ f; false end
    else if not_b (comp env b) then false
    else begin emit op_getfield; emit idx; true end
  | ExnIs (c, e1) ->
    let k = exn_slot c in
    if k < 0 then begin comp_err := "unknown exception " ^^ c; false end
    else if not_b (comp env e1) then false
    else begin
      (if exn_has_arg c then begin emit op_getfield; emit 0 end);
      emit op_push; emit op_getglobal; emit k; emit op_eq;
      true
    end
  | ExnArg e1 ->
    if not_b (comp env e1) then false
    else begin emit op_getfield; emit 1; true end
  | Reraise e1 ->
    if not_b (comp env e1) then false
    else begin emit 91; true end
  | While (c, b) ->
    (* a backward branch, not a recursive call: there are no tail calls here, and a loop
       of a hundred thousand turns would be a hundred thousand frames *)
    let top = here () in
    if not_b (comp env c) then false
    else begin
      emit op_branchifnot; let exit_at = here () in emit 0;
      if not_b (comp env b) then false
      else begin
        emit op_branch; let back = here () in emit 0;
        patch_branch back top;
        patch_branch exit_at (here ());
        emit op_constint; emit 0;
        true
      end
    end
  | For (x, lo, hi, up, b) ->
    (* the variable and the (once-evaluated) limit are two stack slots; the variable is
       compared with the limit, the body runs with the variable in scope, and the variable
       is stepped in place with ASSIGN *)
    if not_b (comp env lo) then false
    else begin
      emit op_push;
      let e1 = x :: env in
      if not_b (comp e1 hi) then false
      else begin
        emit op_push;
        let e2 = "" :: e1 in
        let top = here () in
        emit op_acc; emit 0; emit op_push;                  (* the limit, copied *)
        emit op_acc; emit 2;                                (* the variable *)
        emit (if up then op_leint else op_geint);
        emit op_branchifnot; let exit_at = here () in emit 0;
        if not_b (comp e2 b) then false
        else begin
          emit op_acc; emit 1;
          emit op_offsetint; emit (if up then 1 else 0 - 1);
          emit op_assign; emit 1;
          emit op_branch; let back = here () in emit 0;
          patch_branch back top;
          patch_branch exit_at (here ());
          emit op_pop; emit 2;
          emit op_constint; emit 0;
          true
        end
      end
    end
  | SetField (b, f, v) ->
    (* the value goes on the stack, the record into the accumulator, and
       SETFIELD takes the one and stores it in the other *)
    let idx = field_index (rec_field_names (rec_type_of_field f)) f 0 in
    if idx < 0 then begin comp_err := "unknown field " ^^ f; false end
    else if not_b (comp env v) then false
    else begin
      emit op_push;
      if not_b (comp ("" :: env) b) then false
      else begin emit op_setfield; emit idx; true end
    end
  | Record fs ->
    let names = rec_field_names (match fs with (f, _) :: _ -> rec_type_of_field f | [] -> "") in
    let bad = ref false in
    let rec ordered l acc = match l with
      | [] -> rev_acc acc []
      | fn :: r ->
        (match assoc_expr fs fn with
         | Ok x -> ordered r (x :: acc)
         | Err m -> comp_err := m; bad := true; []) in
    let es = ordered names [] in
    if !bad then false else comp_block env 0 es
  | With (base, fs) ->
    let names = rec_field_names (match fs with (f, _) :: _ -> rec_type_of_field f | [] -> "") in
    let rec count l = match l with [] -> 0 | _ :: r -> 1 + count r in
    let n = count names in
    if n = 0 then begin comp_err := "not a record"; false end
    else if not_b (comp env base) then false
    else begin
      emit op_push;
      (* the base stays on the stack while the fields are built, so it moves
         one slot further down with each of them *)
      let ok = ref true in
      let rec go i l = match l with
        | [] -> ()
        | fn :: r ->
          (match assoc_expr fs fn with
           | Ok x ->
             let rec pad k m = if k = 0 then m else pad (k - 1) ("" :: m) in
             if not_b (comp (pad i ("" :: env)) x) then ok := false
           | Err _ ->
             emit op_acc; emit i;
             emit op_getfield; emit (field_index names fn 0));
          if !ok then
            (match r with
             | [] -> ()
             | _ -> emit op_push; go (i + 1) r) in
      go 0 (rev_acc names []);
      if not_b !ok then false
      else begin
        (if n <= 3 then
           emit (if n = 1 then op_makeblock1 else if n = 2 then op_makeblock2 else op_makeblock3)
         else begin emit op_makeblock; emit n end);
        emit 0;
        emit op_pop; emit 1;
        true
      end
    end
  | Try (body, name, handler) ->
    emit op_pushtrap; let hp = here () in emit 0;
    (* PUSHTRAP leaves a four-word frame on the stack, so everything in the
       body is that much further from the accumulator *)
    let benv = "" :: "" :: "" :: "" :: env in
    if not_b (comp benv body) then false
    else begin
      emit op_poptrap;
      emit op_branch; let skip = here () in emit 0;
      patch_branch hp (here ());
      (* the raise leaves its value in the accumulator and the frame is
         gone, so a handler that names it has to put it on the stack *)
      let henv = if string_equal name "_" then env
                 else begin emit op_push; name :: env end in
      if not_b (comp henv handler) then false
      else begin
        (if not_b (string_equal name "_") then begin emit op_pop; emit 1 end);
        patch_branch skip (here ());
        true
      end
    end
  | _ -> comp_err := "this is not compiled yet"; false

(* field 0 comes from the accumulator and the rest from the stack, so the
   arguments are pushed last-first and the first is left in the accumulator *)
and comp_block env tag es =
  let rec count l = match l with [] -> 0 | _ :: r -> 1 + count r in
  let n = count es in
  if n = 0 then begin emit op_constint; emit 0; true end
  else begin
    let rec rev l acc = match l with [] -> acc | x :: r -> rev r (x :: acc) in
    let rec push_rest l e = match l with
      | [] -> true
      | x :: r ->
        if not_b (comp e x) then false
        else begin emit op_push; push_rest r ("" :: e) end in
    (* fields 1..n-1, pushed last first, so that sp[0] is field 1 *)
    let rest = rev (match es with [] -> [] | _ :: r -> r) [] in
    if not_b (push_rest rest env) then false
    else begin
      let e2 =
        let rec pad k l = if k = 0 then l else pad (k - 1) ("" :: l) in
        pad (n - 1) env in
      match es with
      | [] -> false
      | first :: _ ->
        if not_b (comp e2 first) then false
        else begin
          (if n <= 3 then begin
             emit (if n = 1 then op_makeblock1 else if n = 2 then op_makeblock2 else op_makeblock3);
             emit tag
           end else begin emit op_makeblock; emit n; emit tag end);
          true
        end
    end
  end


(* ---- match ----
   The scrutinee is kept on the stack while the arms are tried in order.
   Each arm tests its pattern, branching to the next arm on any failure;
   SWITCH is what reads a constructor's tag, since nothing else does, and a
   table whose entries all lead away except one is how a single tag is
   tested.  Binding happens only once an arm has matched, so a failure
   never has to undo a push. *)
and comp_path env depth path =
  emit op_acc; emit depth;
  let rec go l = match l with
    | [] -> ()
    | i :: r -> emit op_getfield; emit i; go r in
  go path

and comp_test env depth path pat fails = match pat with
  | PWild -> true
  | PVar _ -> true
  | PInt n ->
    comp_path env depth path; emit op_push; emit op_constint; emit n; emit op_eq;
    emit op_branchifnot; fails := here () :: !fails; emit 0; true
  | PBool b ->
    comp_path env depth path; emit op_push; emit op_constint; emit (if b then 1 else 0);
    emit op_eq; emit op_branchifnot; fails := here () :: !fails; emit 0; true
  | PRec fs ->
    (* a record has one shape, so only the sub-patterns can fail *)
    let ok = ref true in
    let rec go l = match l with
      | [] -> ()
      | (fn, q) :: r ->
        let idx = field_index (rec_field_names (rec_type_of_field fn)) fn 0 in
        if idx < 0 then begin comp_err := "unknown field " ^^ fn; ok := false end
        else begin
          if not_b (comp_test env depth (path_snoc path idx) q fails) then ok := false
          else go r
        end in
    go fs; !ok
  | PTuple sub -> comp_subtests env depth path sub 0 fails
  | PCon (c, sub) ->
    (match ctor_layout c with
     | Err m -> comp_err := m; false
     | Ok (nconsts, nblocks, idx, arity) ->
       comp_path env depth path;
       emit op_switch; emit (nconsts lor (nblocks lsl 16));
       let base = here () in
       let total = nconsts + nblocks in
       let i = ref 0 in
       while !i < total do emit 0; i := !i + 1 done;
       (* everything that is not this constructor leaves by here *)
       let away = here () in
       emit op_branch; fails := here () :: !fails; emit 0;
       let cont = here () in
       let want = if arity = 0 then idx else nconsts + idx in
       let k = ref 0 in
       while !k < total do
         code_wr (base + !k) ((if !k = want then cont else away) - (base + !k) + !k);
         k := !k + 1
       done;
       if arity = 0 then true else comp_subtests env depth path sub 0 fails)

and comp_subtests env depth path l i fails = match l with
  | [] -> true
  | p :: r ->
    if not_b (comp_test env depth (path_snoc path i) p fails) then false
    else comp_subtests env depth path r (i + 1) fails

and path_snoc path i = match path with
  | [] -> [i]
  | x :: r -> x :: path_snoc r i

(* once an arm has matched, its variables are pushed in order *)
and comp_bind env depth path pat pushed = match pat with
  | PVar x ->
    comp_path env (depth + pushed) path; emit op_push;
    Ok (x :: env, pushed + 1)
  | PWild -> Ok (env, pushed)
  | PInt _ -> Ok (env, pushed)
  | PBool _ -> Ok (env, pushed)
  | PTuple sub -> comp_binds env depth path sub 0 pushed
  | PCon (_, sub) -> comp_binds env depth path sub 0 pushed
  (* every named field binds, not only the first: this is what made
     { x = a; y = b } leave b unbound *)
  | PRec fs ->
    let rec go l e n = match l with
      | [] -> Ok (e, n)
      | (fn, q) :: r ->
        let idx = field_index (rec_field_names (rec_type_of_field fn)) fn 0 in
        if idx < 0 then Err ("unknown field " ^^ fn)
        else
          (match comp_bind e depth (path_snoc path idx) q n with
           | Err m -> Err m
           | Ok (e2, n2) -> go r e2 n2) in
    go fs env pushed

and comp_binds env depth path l i pushed = match l with
  | [] -> Ok (env, pushed)
  | p :: r ->
    (match comp_bind env depth (path_snoc path i) p pushed with
     | Err m -> Err m
     | Ok (e2, n2) -> comp_binds e2 depth path r (i + 1) n2)

(* The slot an arm's pattern has in a SWITCH table: constants first, then the constructors that
   carry arguments, as the machine numbers them.  -1 is an arm that takes anything (_ or a name),
   -2 one that is not a plain constructor pattern, which rules the dispatch out. *)
and arm_slot pat = match pat with
  | PWild -> 0 - 1
  | PVar _ -> 0 - 1
  | PCon (c, _) ->
    (match ctor_layout c with
     | Ok (nc, _, idx, arity) -> if arity = 0 then idx else nc + idx
     | Err _ -> 0 - 2)
  | _ -> 0 - 2

(* the constructors' shape if the whole match can be one dispatch: every arm a constructor of the
   one type or a catch-all, and at least two constructor arms; else (-1, 0) *)
and dispatch_shape arms =
  let rec go l shape count = match l with
    | [] -> if count >= 2 then shape else (0 - 1, 0)
    | (pat, _) :: r ->
      (match pat with
       | PCon (c, _) ->
         (match ctor_layout c with
          | Ok (nc, nb, _, _) ->
            let (a, _) = shape in
            if a < 0 then go r (nc, nb) (count + 1)
            else if (let (sc, sb) = shape in sc = nc && sb = nb) then go r shape (count + 1)   (* ints, not a tuple: caml_equal is not in the processor *)
            else (0 - 1, 0)
          | Err _ -> (0 - 1, 0))
       | PWild -> go r shape count
       | PVar _ -> go r shape count
       | _ -> (0 - 1, 0)) in
  go arms (0 - 1, 0) 0

(* the first arm after index i that could take what arm i's pattern would: the same constructor, or
   a catch-all; -1 if none *)
and next_arm i slot l =
  let rec go k l = match l with
    | [] -> 0 - 1
    | (pat, _) :: r ->
      if k > i && (let sl = arm_slot pat in sl = slot || sl = 0 - 1 || slot = 0 - 1) then k else go (k + 1) r in
  go 0 l

and label_of i labels = match labels with
  | [] -> 0 - 1
  | (k, p) :: r -> if k = i then p else label_of i r

and comp_match env scrut arms =
  let t = !tail_now in
  tail_now := false;
  let (nc, nb) = dispatch_shape arms in
  tail_now := t;
  if nc >= 0 then comp_match_switch env scrut arms nc nb
  else comp_match_chain env scrut arms

(* one SWITCH for the whole match.  Each arm starts at a label of its own; what an arm's nested tests
   or guard cannot match goes on to the next arm that could take the same constructor.  Nothing
   matching leaves 0, as in the chain below. *)
and comp_match_switch env scrut arms nc nb =
  let t = !tail_now in
  tail_now := false;
  if not_b (comp env scrut) then false
  else begin
    emit op_push;
    let env = scrut_name :: env in
    let depth = stack_idx env scrut_name 0 in
    let total = nc + nb in
    emit op_switch; emit (nc lor (nb lsl 16));
    let base = here () in
    let rec zeros k = if k > 0 then begin emit 0; zeros (k - 1) end in
    zeros total;
    let labels = ref [] and pend = ref [] and ends = ref [] and ok = ref true in
    let rec go i l = match l with
      | [] -> ()
      | (pat, body) :: r ->
        if !ok then begin
          let here_now = here () in
          labels := (i, here_now) :: !labels;
          let nxt = next_arm i (arm_slot pat) arms in
          let fails = ref [] in
          let tested = match pat with
            | PCon (_, subs) -> comp_subtests env depth [] subs 0 fails
            | _ -> true in
          if not_b tested then ok := false
          else begin
            match comp_bind env depth [] pat 0 with
            | Err m -> comp_err := m; ok := false
            | Ok (env2, pushed) ->
              let (guard, body) = match body with Guard (g, b) -> (Some g, b) | _ -> (None, body) in
              let gfail = ref 0 in
              let guard_ok = match guard with
                | None -> true
                | Some g ->
                  if not_b (comp env2 g) then false
                  else begin emit op_branchifnot; gfail := here (); emit 0; true end in
              if not_b guard_ok then ok := false
              else if not_b (tail_now := t; comp env2 body) then ok := false
              else begin
                (if pushed > 0 then begin emit op_pop; emit pushed end);
                emit op_branch; ends := here () :: !ends; emit 0;
                (* a failed guard gives back the variables and goes to the next arm that could match *)
                (if !gfail > 0 then begin
                   code_wr !gfail (here () - !gfail);
                   (if pushed > 0 then begin emit op_pop; emit pushed end);
                   emit op_branch; pend := (nxt, here ()) :: !pend; emit 0
                 end);
                let rec add l = match l with [] -> () | p :: t -> pend := (nxt, p) :: !pend; add t in
                add !fails;
                go (i + 1) r
              end
          end
        end in
    go 0 arms;
    if not_b !ok then false
    else begin
      let rec first_arm slot k l = match l with
        | [] -> 0 - 1
        | (pat, _) :: r ->
          let sl = arm_slot pat in
          if sl = slot || sl = 0 - 1 then k else first_arm slot (k + 1) r in
      (* Match_failure, predefined global 7, raised -- but only if some path can get there: a slot no
         arm takes, or a nested pattern or guard with no later arm to fall to *)
      let rec open_slot s = s < total && (first_arm s 0 arms < 0 || open_slot (s + 1)) in
      let rec open_pend l = match l with [] -> false | (t, _) :: r -> t < 0 || open_pend r in
      let nomatch = here () in
      (if open_slot 0 || open_pend !pend then emit_match_failure ());
      let fin = here () in
      let rec resolve l = match l with
        | [] -> ()
        | (t, p) :: r ->
          code_wr p ((if t < 0 then nomatch else label_of t !labels) - p); resolve r in
      resolve !pend;
      let rec fill s =
        if s < total then begin
          let a = first_arm s 0 arms in
          let target = if a < 0 then nomatch else label_of a !labels in
          code_wr (base + s) (target - base);
          fill (s + 1)
        end in
      fill 0;
      let rec patch l = match l with
        | [] -> ()
        | a :: t -> code_wr a (fin - a); patch t in
      patch !ends;
      emit op_pop; emit 1;
      true
    end
  end

and comp_match_chain env scrut arms =
  let t = !tail_now in
  tail_now := false;
  if not_b (comp env scrut) then false
  else begin
    emit op_push;
    let env = scrut_name :: env in
    let ends = ref [] in
    let ok = ref true in
    let rec go l = match l with
      | [] ->
        (* nothing matched: Match_failure, predefined global 7, raised *)
        emit_match_failure ()
      | (pat, body) :: r ->
        let fails = ref [] in
        let depth = stack_idx env scrut_name 0 in
        if not_b (comp_test env depth [] pat fails) then ok := false
        else begin
          match comp_bind env depth [] pat 0 with
          | Err m -> comp_err := m; ok := false
          | Ok (env2, pushed) ->
            (* a when guard is tested with the variables bound; if it fails they are
               popped and the next arm is tried, as if the pattern had not matched *)
            let (guard, body) = match body with Guard (g, b) -> (Some g, b) | _ -> (None, body) in
            let gfail = ref 0 in
            let guard_ok = match guard with
              | None -> true
              | Some g ->
                if not_b (comp env2 g) then false
                else begin emit op_branchifnot; gfail := here (); emit 0; true end in
            if not_b guard_ok then ok := false
            else if not_b (tail_now := t; comp env2 body) then ok := false
            else begin
              (if pushed > 0 then begin emit op_pop; emit pushed end);
              emit op_branch; ends := here () :: !ends; emit 0;
              (if !gfail > 0 then begin
                 code_wr !gfail (here () - !gfail);
                 (if pushed > 0 then begin emit op_pop; emit pushed end)
               end);
              let next = here () in
              let rec patch l = match l with
                | [] -> ()
                | a :: t -> code_wr a (next - a); patch t in
              patch !fails;
              go r
            end
        end in
    go arms;
    if not_b !ok then false
    else begin
      let fin = here () in
      let rec patch l = match l with
        | [] -> ()
        | a :: t -> code_wr a (fin - a); patch t in
      patch !ends;
      emit op_pop; emit 1;
      true
    end
  end

(* how many arguments the external at the head of this application takes, if the
   head is one and not shadowed, and the call has that many; else -1 *)
and ext_arity env e =
  let rec head t n = match t with
    | App (f, _) -> head f (n + 1)
    | Var x -> (x, n)
    | _ -> ("", n) in
  let (x, nargs) = head e 0 in
  if string_equal x "" then 0 - 1
  else if stack_idx env x 0 >= 0 || stack_idx !cap x 0 >= 0 || glob_slot !globals x >= 0 then 0 - 1
  else match find_ext x !externals with
    | Some (_, _, n) -> if nargs >= n then n else 0 - 1
    | None -> 0 - 1

(* the first argument goes in the accumulator and the others on the stack, the last
   pushed first, which is how C_CALLn and the opcodes with operands read them *)
and comp_prim env k c args =
  match args with
  | [] -> false
  | a1 :: rest ->
    let rec push_all l e = match l with
      | [] -> Some e
      | a :: r -> if not_b (comp e a) then None else begin emit op_push; push_all r ("" :: e) end in
    let rec count l = match l with [] -> 0 | _ :: r -> 1 + count r in
    (match push_all (rev_acc rest []) env with
     | None -> false
     | Some e2 ->
       if not_b (comp e2 a1) then false
       else begin
         (if k = 2 then begin emit (93 + count rest); emit c end
          else if k = 1 then emit c);
         true
       end)

(* emit the closure bodies that were set aside, each where the code is up to; a body may set more
   aside.  GRAB's partial application returns a closure pointing one word before the GRAB, where
   RESTART has to be waiting to unpack what was saved; without it the second call lands on whatever
   preceded the function and takes the machine with it. *)
and comp_pending () =
  match !pending_bodies with
  | [] -> true
  | (p, (ps, body, caps)) :: rest ->
    pending_bodies := rest;
    let rec count l = match l with [] -> 0 | _ :: r -> 1 + count r in
    let n = count ps in
    em_reset ();
    (if n > 1 then emit op_restart);
    patch_branch p (here ());
    (if n > 1 then begin emit op_grab; emit (n - 1) end);
    let saved = !cap in
    cap := caps;
    let r = (tail_now := true; comp ps body) in
    cap := saved;
    if not_b r then begin pending_bodies := []; false end
    else begin emit op_return; emit n; comp_pending () end

(* let rec f = ... and g = ... in body.  A slot on the stack for each function holds 0 until its
   closure exists; each closure is built capturing those slots (and what else it uses), then each
   slot a closure captured is patched, in the closure, to the closure it stands for.  The names
   are then ordinary locals of the body. *)
and comp_letrecs env bs body =
  let t = !tail_now in
  tail_now := false;
  let rec count l = match l with [] -> 0 | _ :: r -> 1 + count r in
  let n = count bs in
  let rec dummies l e = match l with
    | [] -> e
    | (nm, _) :: r -> emit op_constint; emit 0; emit op_push; dummies r (nm :: e) in
  let env2 = dummies bs env in
  let rec names l = match l with [] -> [] | (nm, _) :: r -> nm :: names r in
  let group = names bs in
  let ok = ref true in
  let made : (string * string list) list ref = ref [] in
  let rec build l = match l with
    | [] -> ()
    | (nm, b) :: r ->
      if !ok then begin
        (match b with
         | Fun (_, _) ->
           if not_b (comp env2 b) then ok := false
           else begin
             made := (nm, !last_caps) :: !made;
             emit op_assign; emit (stack_idx env2 nm 0);
             build r
           end
         | _ -> comp_err := "let rec needs a function"; ok := false)
      end in
  build bs;
  if not_b !ok then false
  else begin
    let rec patch_fns l = match l with
      | [] -> ()
      | (fname, caps) :: r ->
        let rec go cs p = match cs with
          | [] -> ()
          | c :: cr ->
            (if mem_name c group then begin
               emit op_acc; emit (stack_idx env2 c 0); emit op_push;
               emit op_acc; emit (stack_idx ("" :: env2) fname 0);
               emit op_setfield; emit (2 + p)
             end);
            go cr (p + 1) in
        go caps 0;
        patch_fns r in
    patch_fns !made;
    if not_b (tail_now := t; comp env2 body) then false
    else begin emit op_pop; emit n; true end
  end

and comp_con env c args =
  match ctor_layout c with
  | Err m -> comp_err := m; false
  | Ok (_, _, idx, arity) ->
    if arity = 0 then begin emit op_constint; emit idx; true end
    else comp_block env idx args

(* accu holds the left operand and the stack the right, so the right is
   compiled first *)
and comp_binop env op a b =
  let fprim =
    if string_equal op "+." then prim_add_float
    else if string_equal op "-." then prim_sub_float
    else if string_equal op "*." then prim_mul_float
    else if string_equal op "/." then prim_div_float
    else 0 - 1 in
  if fprim >= 0 then begin
    if not_b (comp env b) then false
    else begin
      emit op_push;
      if not_b (comp ("" :: env) a) then false
      else begin emit op_c_call2; emit fprim; true end
    end
  end
  (* > and >= are < and <= the other way about.  The floating-point
     peripheral has no greater-than, and the comparisons now dispatch on
     the operands' tags in the VM, so it is cheaper to swap here than to
     teach the hardware an operation it does not have. *)
  else if string_equal op ">" then comp_binop env "<" b a
  else if string_equal op ">=" then comp_binop env "<=" b a
  else begin
    if not_b (comp env b) then false
    else begin
    emit op_push;
    if not_b (comp ("" :: env) a) then false
    else begin
      let o =
        if string_equal op "+" then op_addint
        else if string_equal op "-" then op_subint
        else if string_equal op "*" then op_mulint
        else if string_equal op "/" then op_divint
        else if string_equal op "mod" then op_modint
        else if string_equal op "land" then op_andint
        else if string_equal op "lor" then op_orint
        else if string_equal op "lxor" then op_xorint
        else if string_equal op "lsl" then op_lslint
        else if string_equal op "lsr" then op_lsrint
        else if string_equal op "=" then op_eq
        else if string_equal op "<>" then op_neq
        else if string_equal op "<" then op_ltint
        else if string_equal op "<=" then op_leint
        else if string_equal op ">" then op_gtint
        else if string_equal op ">=" then op_geint
        else 0 - 1 in
      if o < 0 then begin comp_err := op ^^ " is not compiled yet"; false end
      else begin emit o; true end
    end
    end
  end


(* A whole phrase: compile it above the program, point the doorway at it,
   and call.  A top-level binding takes a global slot -- the same one again
   if the name is being redefined -- and a recursive one is registered
   before its body is compiled, so the body can find it. *)
let slot_for name =
  let g = glob_slot !globals name in
  if g >= 0 then g
  else begin
    let k = !next_global in
    if k >= globals_max then begin comp_err := "no globals left"; 0 - 1 end
    else begin
      next_global := k + 1;
      globals := (name, k) :: !globals;
      k
    end
  end

(* what an image in progress has collected: where each phrase's code starts
   (latest first), and the literals, which become heap blocks at the end *)
let img_frags : int list ref = ref []
let img_strs : (string * int) list ref = ref []
let img_flts : (float * int) list ref = ref []
(* image_end is typed into a session that is compiling for an image, so it
   cannot be compiled into it: run_phrase answers it itself, through this *)
let img_end_hook = ref (fun (_ : int) -> 0)

(* A literal cannot be written into the heap from here, but it can be
   handed through the doorway: a phrase of four instructions puts the
   argument into a global, and from then on the text is fetched with
   GETGLOBAL, which works inside a closure as well as out. *)
let install_literal slot (t : string) =
  let st = here () in
  emit op_acc; emit 0;
  emit op_setglobal; emit slot;
  emit op_constint; emit 0;
  emit op_return; emit 1;
  io_write prog_words_reg (here ());
  code_wr !doorway op_branch;
  patch_branch (!doorway + 1) st;
  let _ = dispatch (magic t) in ()

let install_float slot (v : float) =
  let st = here () in
  emit op_acc; emit 0;
  emit op_setglobal; emit slot;
  emit op_constint; emit 0;
  emit op_return; emit 1;
  io_write prog_words_reg (here ());
  code_wr !doorway op_branch;
  patch_branch (!doorway + 1) st;
  let _ = dispatch (magic v) in ()

let rec install_floats l = match l with
  | [] -> ()
  | v :: r ->
    (if flit_slot !float_lits v < 0 then begin
       let k = !next_global in
       next_global := k + 1;
       float_lits := (v, k) :: !float_lits;
       if !img_mode then img_flts := (v, k) :: !img_flts else install_float k v
     end);
    install_floats r

(* A function of the compiler's own, put where compiled code can call it:
   the same doorway trick as a literal, but the value handed over is a
   closure.  Afterwards the name is an ordinary global, so it is reached
   with GETGLOBAL and applied like anything else -- inside a closure as
   well as out. *)
let install_fn nm (v : int) =
  let k = !next_global in
  next_global := k + 1;
  globals := (nm, k) :: !globals;
  let st = here () in
  emit op_acc; emit 0;
  emit op_setglobal; emit k;
  emit op_constint; emit 0;
  emit op_return; emit 1;
  io_write prog_words_reg (here ());
  code_wr !doorway op_branch;
  patch_branch (!doorway + 1) st;
  let _ = dispatch v in ()

let rec install_all l = match l with
  | [] -> ()
  | t :: r ->
    (if lit_slot !literals t < 0 then begin
       let k = !next_global in
       next_global := k + 1;
       literals := (t, k) :: !literals;
       if !img_mode then img_strs := (t, k) :: !img_strs else install_literal k t
     end);
    install_all r

let run_phrase_body e name =
  comp_err := "";
  em_reset ();
  (* the literals first, each into a global of its own, before anything
     that refers to them is compiled *)
  install_all (strs_in e []);
  install_floats (floats_in e []);
  let start = here () in
  let ok = match e with
    | LetRecs (bs, Var _) ->
      (* a top-level group: every name has its global slot before any body is compiled, so
         each can reach the others, and each closure is stored in its slot *)
      let rec reserve l = match l with
        | [] -> true
        | (n, _) :: r -> if slot_for n < 0 then false else reserve r in
      let rec each l = match l with
        | [] -> true
        | (n, b) :: r ->
          if not_b (comp [] b) then false
          else begin emit op_setglobal; emit (slot_for n); each r end in
      if reserve bs && each bs then begin emit op_constint; emit 0; emit op_return; emit 1; true end
      else false
    | Let (recursive, n, bound, Var v) when string_equal v n ->
      let slot = if recursive then slot_for n else (0 - 1) in
      if comp [] bound then begin
        let slot = if slot >= 0 then slot else slot_for n in
        (* -1 is both "not allocated yet" above and "none left" from
           slot_for, so the second call has to be checked or a setglobal
           with a negative slot is emitted *)
        if slot < 0 then begin comp_err := "no globals left"; false end
        else begin
          emit op_push;
          emit op_setglobal; emit slot;
          emit op_acc; emit 0;
          emit op_return; emit 2;
          true
        end
      end else false
    | _ -> if comp [] e then begin emit op_return; emit 1; true end else false in
  let ok = if ok then comp_pending () else begin pending_bodies := []; false end in
  (* what was emitted, on the console: there is no other way to look at it *)
  (if !dump_code && ok then begin
     uart_puts "emit ["; uart_dec start; uart_puts ".."; uart_dec (here ()); uart_puts "]:";
     let i = ref start in
     while !i < here () do
       uart_putc ' '; uart_dec (code_rd !i); i := !i + 1
     done;
     uart_putc '\n'
   end);
  if not_b ok then Err !comp_err
  else if !img_mode then begin
    (* for an image: remember where this phrase's code starts, and do not run it *)
    img_frags := start :: !img_frags;
    Ok 0
  end
  else if !doorway < 0 then Err "the doorway was not found"
  else begin
    if here () >= 131000 then Err "out of code space"      (* the code window is 128K words *)
    else begin
    io_write prog_words_reg (here ());
    code_wr !doorway op_branch;
    patch_branch (!doorway + 1) start;
    Ok (dispatch 0)
    end
  end

(* image_end is typed into a session that is compiling for an image, so it
   cannot be compiled into it: it is answered here, before anything is compiled *)
let run_phrase e name =
  match e with
  | App (Var f, _) when !img_mode && string_equal f "image_end" -> Ok (!img_end_hook 0)
  | _ -> run_phrase_body e name

(* what came back is the accumulator, which for an int or a bool is the
   value itself; a function stays in its global and is not brought out *)
let float_printer = ref (fun (_ : float) -> ())
external array_length : 'a array -> int = "%array_length"
let is_nil (v : int) = v = 0     (* the empty list is the immediate 0 *)
let rec print_compiled ty v = match repr ty with
  | TInt -> put_int v
  | TBool -> puts (if v = 1 then "true" else "false")
  (* what came back is the string itself, which arrived as the
     accumulator and needs only to be read as one again *)
  | TString -> putc '"'; puts (magic v); putc '"'
  | TFloat -> (!float_printer) (magic v)
  | TArrow (_, _) -> puts "<fun>"
  (* an array is a block of its elements; a list is a chain of two-field blocks ending in the immediate 0 *)
  | TCon (cn, [t]) when string_equal cn "array" ->
    puts "[|";
    for i = 0 to array_length (magic v) - 1 do
      (if i > 0 then puts "; ");
      print_compiled t (array_get (magic v) i)
    done;
    puts "|]"
  | TCon (cn, [t]) when string_equal cn "list" ->
    putc '[';
    let cell = ref v and first = ref true in
    while not_b (is_nil (magic !cell)) do
      (if not_b !first then puts "; ");
      first := false;
      print_compiled t (array_get (magic !cell) 0);
      cell := array_get (magic !cell) 1
    done;
    putc ']'
  | _ -> puts "<value>"


(* ---- evaluating a line, whichever way it came ---- *)
(* Printing a double, without caml_format_float -- which this processor does
   not have, and which would be a page of C if it did.  Six digits after the
   point, the last one rounded, and a trailing zero kept so that a float
   always looks like one: 3. rather than 3.  Values too large for an int are
   printed as a mantissa and a power of ten, which is what they are. *)
let print_float (x : float) =
  if not (flt_eq x x) then puts "nan"
  else begin
    let neg = flt_lt x 0.0 in
    let a = if neg then ~-. x else x in
    if neg then putc '-';
    if flt_le 1e18 a then puts "inf"        (* anything this big, near enough *)
    else begin
      (* the whole part, digit by digit from the top, so that values beyond
         an int's range still print *)
      let rec scale_of p acc = if flt_lt a p then acc else scale_of (p *. 10.0) (acc + 1) in
      let digits = scale_of 1.0 0 in
      let rest = ref a in
      if digits = 0 then putc '0'
      else begin
        let p = ref 1.0 in
        for _ = 2 to digits do p := !p *. 10.0 done;
        for _ = 1 to digits do
          let d = int_of_float (!rest /. !p) in
          putc (char_of_int (48 + d));
          rest := !rest -. float_of_int d *. !p;
          p := !p /. 10.0
        done
      end;
      putc '.';
      (* Six places, rounded at the last, with trailing zeros dropped: OCaml
         prints 3.75 and 6., not 3.750000 and 6.000000. *)
      let f = !rest *. 1000000.0 +. 0.5 in
      let n = ref (int_of_float f) in
      if !n >= 1000000 then n := 999999;
      let keep = ref 6 in
      let m = ref !n in
      while !keep > 0 && !m mod 10 = 0 do m := !m / 10; keep := !keep - 1 done;
      let d = ref 1 in
      for _ = 2 to !keep do d := !d * 10 done;
      let r = ref !m in
      for _ = 1 to !keep do
        let k = !r / !d in
        putc (char_of_int (48 + k));
        r := !r - k * !d;
        d := !d / 10
      done
    end
  end

let () = float_printer := print_float
let rec print_value v = match v with
  | VInt n -> put_int n
  | VFloat f -> print_float f
  | VBool b -> puts (if b then "true" else "false")
  (* printed back the way it would be written, so that a newline in a
     string does not come out as a line break in the middle of the value *)
  | VStr s ->
    putc '"';
    for i = 0 to string_length s - 1 do
      let c = int_of_char (string_get s i) in
      if c = 34 || c = 92 then begin putc '\\'; putc (char_of_int c) end
      else if c = 10 then begin putc '\\'; putc 'n' end
      else if c = 13 then begin putc '\\'; putc 'r' end
      else if c = 9 then begin putc '\\'; putc 't' end
      else putc (char_of_int c)
    done;
    putc '"'
  | VClosure _ -> puts "<fun>"
  | VBuiltin _ -> puts "<fun>"
  | VTuple l -> putc '('; print_commas l; putc ')'
  | VRec l -> puts "{ "; print_fields l; puts " }"
  | VCon (c, []) when string_equal c "[]" -> puts "[]"
  | VCon (c, [_; _]) when string_equal c "::" ->
    putc '['; print_items v; putc ']'
  | VCon (c, []) -> puts c
  | VCon (c, [a]) -> puts c; putc ' '; print_arg a
  | VCon (c, l) -> puts c; putc ' '; putc '('; print_commas l; putc ')'

and print_fields l = match l with
  | [] -> ()
  | [(f, v)] -> puts f; puts " = "; print_value v
  | (f, v) :: r -> puts f; puts " = "; print_value v; puts "; "; print_fields r

and print_commas l = match l with
  | [] -> ()
  | [v] -> print_value v
  | v :: r -> print_value v; puts ", "; print_commas r

(* the spine of a list, without the brackets *)
and print_items v = match v with
  | VCon (c, [h; t]) when string_equal c "::" ->
    print_value h;
    (match t with
     | VCon (d, []) when string_equal d "[]" -> ()
     | _ -> puts "; "; print_items t)
  | _ -> ()

(* a constructor's argument needs parentheses if it is itself applied *)
and print_arg v = match v with
  | VCon (c, _ :: _) when not_b (string_equal c "::") ->
    putc '('; print_value v; putc ')'
  | _ -> print_value v

(* The pervasives: a value and a type for each, so that "sin 0.5" needs no
   declaration and "sin 1" is refused before it runs. *)
let tin  = TCon ("in_channel", [])
let tout = TCon ("out_channel", [])
let f2f  = TArrow (TFloat, TFloat)
let ff2f = TArrow (TFloat, TArrow (TFloat, TFloat))

let builtins =
  (* sqrt and abs_float are the FPU's own, emitted as primitives; the
     series functions that used to sit beside them -- exp, log, sin, cos,
     tan, asin, acos, atan -- were only ever reachable from the
     tree-walker, so they went with it and come back as source over NFS. *)
  [ ("sqrt", 1, f2f); ("abs_float", 1, f2f);

    ("float_of_int", 1, TArrow (TInt, TFloat));
    ("int_of_float", 1, TArrow (TFloat, TInt)) ]

let rec builtin_values l = match l with
  | [] -> []
  | (n, arity, _) :: rest -> (n, VBuiltin (n, arity, [])) :: builtin_values rest

let rec builtin_types l = match l with
  | [] -> []
  | (n, _, t) :: rest -> (n, Forall ([], t)) :: builtin_types rest

let rec builtin_types_names l = match l with
  | [] -> []
  | (n, _, _) :: rest -> (n, (0, 0, 0)) :: builtin_types_names rest

let session = ref (builtin_values builtins)


(* A name used but never bound is an error in the definition, not in the
   call that finds out: OCaml says so when the let is typed, and a mini-ML
   that waits until the closure runs gives "unbound fact" to someone who
   has just seen "val fact = <fun>".  This walks an expression for the
   first free name, with the session's own bindings counted as bound. *)
(* "ms" is the one name the evaluator answers for without a binding *)
(* The session's types, beside its values.  A top-level binding is parsed as
   "let x = e in x", so its scheme is generalised from the right-hand side
   and kept here; everything else is inferred against what is already bound. *)
let type_session : (string * scheme) list ref = ref (builtin_types builtins)

let infer_line e = match e with
  | LetRecs (bs, Var first) ->
    let rec fresh l = match l with
      | [] -> []
      | (n, _) :: r -> (n, fresh_tv ()) :: fresh r in
    let tvs = fresh bs in
    let rec extend l e = match l with
      | [] -> e
      | (n, t) :: r -> (n, Forall ([], t)) :: extend r e in
    let inner = extend tvs !type_session in
    let rec tv_of n l = match l with
      | [] -> fresh_tv ()
      | (m, t) :: r -> if string_equal m n then t else tv_of n r in
    let rec go l = match l with
      | [] -> Ok ()
      | (n, b) :: r ->
        (match infer inner b with
         | Err m -> Err m
         | Ok tb -> match unify (tv_of n tvs) tb with Err m -> Err m | Ok () -> go r) in
    (match go bs with
     | Err m -> Err m
     | Ok () ->
       (* every name of the group is known to the session from now on *)
       let rec reg l = match l with
         | [] -> ()
         | (n, _) :: r -> type_session := (n, generalize !type_session (tv_of n tvs)) :: !type_session; reg r in
       reg bs;
       Ok (first, generalize !type_session (tv_of first tvs), tv_of first tvs))
  | Let (recursive, name, bound, Var v) when string_equal v name ->
    let self = fresh_tv () in
    let inner = if recursive then (name, Forall ([], self)) :: !type_session
                else !type_session in
    (match infer inner bound with
     | Err m -> Err m
     | Ok tb ->
       let check = if recursive then unify self tb else Ok () in
       match check with
       | Err m -> Err m
       | Ok () -> Ok (name, generalize !type_session tb, tb))
  | _ -> (match infer !type_session e with
          | Err m -> Err m
          | Ok t -> Ok ("", Forall ([], t), t))

(* a line that starts with # is a directive, not a phrase:
     #image out.img src.ml    compile src.ml to an image on the RAM disk named out.img
   It is read here, so it works wherever the compiler runs -- on the host, where there is no doorway,
   as well as on the machine -- and the work is the same as image_begin, run_file and image_end. *)
let src_echo = ref false          (* name each phrase before it is compiled: for a long source *)

(* where the first thing on the line is: blanks before a directive's # are nothing, as they are in OCaml *)
let lead_blanks () =
  let k = ref 0 in
  while !k < !line_len && char_at !k = 32 do k := !k + 1 done;
  !k

let words_of_line () =
  let acc = ref [] and i = ref (lead_blanks () + 1) in
  while !i < !line_len do
    if char_at !i = 32 then i := !i + 1
    else begin
      let j = ref !i in
      while !j < !line_len && char_at !j <> 32 do j := !j + 1 done;
      acc := substring !i !j :: !acc;
      i := !j
    end
  done;
  rev_acc !acc []

let freeze_on_oob = ref false

let directive () =
  match words_of_line () with
  | [w] when string_equal w "freeze" ->
    (* bring-up: the next bounds error stops the machine in a loop that allocates nothing, so that its memories can be
       read back over JTAG as they were *)
    freeze_on_oob := true; puts "freeze on the first bounds error"; newline ()
  | _ -> puts "error: unknown directive"; newline ()

let evaluate_line_unsafe () =
  if lead_blanks () < !line_len && char_at (lead_blanks ()) = 35 then directive ()
  else if !line_len > 0 then begin
    match tokenize () with
    | Err m -> puts "error: "; puts m; newline ()
    | Ok toks when (match toks with t :: _ -> is_kw t "external" | [] -> false) ->
      (match parse_external (match toks with _ :: r -> r | [] -> []) with
       | Err m -> puts "error: "; puts m; newline ()
       | Ok (name, te, p, rest) ->
         match rest with
         | _ :: _ -> puts "error: unexpected input at the end"; newline ()
         | [] ->
           let known = string_equal name "" || string_equal name "ref"
                       || (match find_ext name (builtin_types_names builtins) with Some _ -> true | None -> false) in
           if known then ()
           else match prim_desc p with
             | None -> puts "error: unknown primitive "; puts p; newline ()
             | Some d ->
               let ty = ty_of_texp (fresh_sub (tyvars_of te [])) te in
               externals := (name, d) :: !externals;
               type_session := (name, generalize !type_session ty) :: !type_session;
               (if not_b !quiet then begin puts "external "; puts name; newline () end))
    | Ok toks when (match toks with t :: _ -> is_kw t "type" | [] -> false) ->
      (* a declaration, not an expression: it binds constructors and has no
         value to print.  type a = ... and b = ... declares each in turn. *)
      let rec decls toks =
        match parse_typedecl toks with
        | Err m -> puts "error: "; puts m; newline ()
        | Ok (name, ps, arms, flds, rest) ->
          let rec add l = match l with
            | [] -> ()
            | (c, args) :: r ->
              constructors := (c, (name, ps, args)) :: !constructors;
              ctor_arities := (c, count_list args) :: !ctor_arities;
              add r in
          add arms;
          let rec names_of l = match l with
            | [] -> []
            | (c, _) :: r -> c :: names_of r in
          (match arms with
           | [] -> ()
           | _ -> type_ctors := (name, names_of arms) :: !type_ctors);
          let rec addf l names = match l with
            | [] -> rev_acc names []
            | (f, te) :: r ->
              fields := (f, (name, ps, te)) :: !fields;
              addf r (f :: names) in
          (match flds with
           | [] -> ()
           | _ -> rec_order := (name, addf flds []) :: !rec_order);
          puts "type "; puts name; newline ();
          match rest with
          | [] -> ()
          | t :: more when is_kw t "and" -> decls more
          | t :: _ ->
            puts "error: unexpected input at the end";
            if is_kw t "or" then puts " (constructors are separated by |)";
            newline () in
      decls (match toks with _ :: r -> r | [] -> [])
    | Ok toks ->
      let top_let = match toks with t :: _ -> is_kw t "let" | [] -> false in
      let parsed = match toks with
        | t :: rest when is_kw t "let" -> parse_let rest false
        | _ -> parse_seq toks in
      match parsed with
      | Err m -> puts "error: "; puts m; newline ()
      | Ok (_, _ :: _) -> puts "error: unexpected input at the end"; newline ()
      | Ok (e, []) ->
        match infer_line e with
        | Err m ->
          puts "error: "; puts m;
          (* the usual cause of an unbound name: a function that calls
             itself, written without rec, which binds nothing for its own
             body *)
          (match e with
           | Let (false, name, _, _) when string_equal m ("unbound " ^^ name) ->
             puts " (did you mean \"let rec\"?)"
           | _ -> ());
          newline ()
        | Ok (bound_name, sc, ty) ->
        let t0 = now () in
        (* compiled code raises as the machine does: a recursion past the
           stack reaches here rather than halting the processor *)
        (match (try run_phrase e bound_name with
                | Stack_overflow -> Err "stack overflow"
                | Out_of_memory -> Err "out of memory"
                | Invalid_argument _ -> Err "index out of bounds"
                | Match_failure _ -> Err "exception Match_failure"
                | Not_found -> Err "exception Not_found"
                | Division_by_zero -> Err "exception Division_by_zero"
                | End_of_file -> Err "exception End_of_file"
                | Failure m -> Err ("exception Failure \"" ^^ m ^^ "\"")
                | Sys_error m -> Err ("exception Sys_error \"" ^^ m ^^ "\"")
                | _ -> Err "uncaught exception") with
         | Err m -> puts "error: "; puts m; newline ()
         | Ok v ->
           let elapsed = now () - t0 in
           (* compiling for an image says nothing per phrase (the UART is much slower than the compiler, and nothing was
              run: there is no value to show); only the session's types are kept *)
           (match top_let, e with
            | true, Let (_, name, _, Var _) ->
              type_session := (bound_name, sc) :: !type_session;
              if not_b (!img_mode || !quiet) then begin puts "val "; puts name; puts " : "; puts (type_name ty); puts " = " end
            | _ -> if not_b (!img_mode || !quiet) then begin puts "- : "; puts (type_name ty); puts " = " end);
           if not_b (!img_mode || !quiet) then begin
             print_compiled ty v;
             (if elapsed >= 100 then begin puts "   ("; put_int elapsed; puts " ms)" end);
             newline ()
           end)
  end


(* a phrase, whole: reading, typing, compiling and running it.  The machine raises Stack_overflow when the
   stack is within a margin of its end and Out_of_memory when a collection frees too little; here they are
   reported and the session goes on, rather than leaving an uncaught exception that halts the processor.
   (The stack is 32K words, the heap two 32K-word semi-spaces: what the compiler's own recursion over a
   long phrase has to fit in.) *)
(* where the first ";;" is in the line, outside any string or character literal; -1 if none *)
let find_semis () =
  let n = !line_len in
  let i = ref 0 and r = ref (0 - 1) and inq = ref false in
  while !r < 0 && !i < n do
    let c = char_at !i in
    (if !inq then begin
       (if c = 92 then i := !i + 1 else if c = 34 then inq := false)
     end
     else if c = 34 then inq := true
     else if c = 39 && !i + 2 < n && char_at (!i + 2) = 39 then i := !i + 2
     else if c = 59 && !i + 1 < n && char_at (!i + 1) = 59 then r := !i);
    i := !i + 1
  done;
  !r

let evaluate_line_whole () =
  try evaluate_line_unsafe () with
  | Stack_overflow -> puts "error: stack overflow"; newline ()
  | Out_of_memory -> puts "error: out of memory"; newline ()
  | Invalid_argument _ -> puts "error: index out of bounds"; newline ();
    if !freeze_on_oob then begin puts "frozen"; newline (); while true do () done end
  | Not_found -> puts "error: internal Not_found"; newline ()
  | Failure m -> puts "error: Failure "; puts m; newline ()
  | _ -> puts "error: uncaught exception"; newline ()

(* a typed line may hold several phrases, ended by ";;" *)
let rec evaluate_line () =
  let k = find_semis () in
  if k < 0 then evaluate_line_whole ()
  else begin
    let n = !line_len in
    let rest = create_bytes (n - k - 2) in
    for j = 0 to n - k - 3 do bytes_set rest j (char_of_int (char_at (k + 2 + j))) done;
    line_len := k;
    evaluate_line_whole ();
    for j = 0 to n - k - 3 do bytes_set !line j (bytes_get rest j) done;
    line_len := n - k - 2;
    if !line_len > 0 then evaluate_line ()
  end


(* ==== the keyboard: the bottom six rows of the LCD, typed with the joystick ====
   Two pages: letters, digits and symbols, and ML's words.  A word key types the word and a space, a symbol key the
   symbol, and both go back to the letters.  LAST types the line before again; RETURN compiles and runs the line.
   A press types the key under the highlight; a direction moves it once held for two frames (so the tilt that starts a
   press does not), then repeats every third frame after half a second; it wraps at the edges. *)
type key = { kr : int; kc : int; kw : int; kch : int; klab : string; kact : int }
(* kact: 0 a character (kch), 1 a word and a space, 2 a symbol, 3 space, 4 delete, 5 RETURN, 6 page, 7 the last line *)

let mk r c w ch lab act = { kr = r; kc = c; kw = w; kch = ch; klab = lab; kact = act }
let blank = mk 0 0 1 32 "" 0
let letter_rows = "1234567890qwertyuiopasdfghjkl;zxcvbnm,.'+-*/=()<>\""
let letters =
  let k = make_vect 54 blank in
  for i = 0 to 49 do array_set k i (mk (i / 10) (i mod 10) 1 (int_of_char (string_get letter_rows i)) "" 0) done;
  array_set k 50 (mk 5 0 2 0 "WORD" 6); array_set k 51 (mk 5 2 3 0 "SPACE" 3);
  array_set k 52 (mk 5 5 2 0 "DEL" 4); array_set k 53 (mk 5 7 3 0 "RETURN" 5);
  k
let words =
  let k = make_vect 40 blank and n = ref 0 in
  let put r c w lab act = array_set k !n (mk r c w 0 lab act); n := !n + 1 in
  put 0 0 2 "let" 1; put 0 2 2 "rec" 1; put 0 4 2 "in" 1; put 0 6 2 "fun" 1; put 0 8 2 "->" 1;
  put 1 0 2 "if" 1; put 1 2 2 "then" 1; put 1 4 2 "else" 1; put 1 6 2 "with" 1; put 1 8 1 "|" 1; put 1 9 1 "_" 2;
  put 2 0 3 "match" 1; put 2 3 2 "true" 1; put 2 5 3 "false" 1; put 2 8 2 "not" 1;
  put 3 0 1 "[" 2; put 3 1 1 "]" 2; put 3 2 1 "::" 1; put 3 3 1 ";;" 2; put 3 4 1 ":=" 1;
  put 3 5 1 "!" 2; put 3 6 1 "^" 1; put 3 7 1 "@" 1; put 3 8 1 "<>" 1; put 3 9 1 "." 2;
  put 4 0 3 "begin" 1; put 4 3 2 "end" 1; put 4 5 2 "mod" 1; put 4 7 3 "LAST" 7;
  put 5 0 2 "abc" 6; put 5 2 3 "SPACE" 3; put 5 5 2 "DEL" 4; put 5 7 3 "RETURN" 5;
  k
let nwords = 33
let page = ref 0
let sel = ref 0
let want = ref 0
let keys () = if !page = 0 then letters else words
let nkeys () = if !page = 0 then 54 else nwords
let key i = array_get (keys ()) i

let draw_key i on =
  let k = key i in
  let x = 16 * k.kc and y = 74 + 9 * k.kr and w = 16 * k.kw - 1 in
  rect x y w 8 (if on then 4 else 1);
  let n = if k.kch <> 0 then 1 else string_length k.klab in
  at (x + (w + 1 - 8 * n) / 2) y; paper 16;
  colour (if on then 0 else if k.kact <> 0 then 7 else 2);
  if k.kch <> 0 then draw_char k.kch
  else for j = 0 to n - 1 do draw_char (int_of_char (string_get k.klab j)) done

let draw_keyboard () =
  rect 0 72 160 56 0;
  for i = 0 to nkeys () - 1 do draw_key i (i = !sel) done

(* the key of a row that covers a column *)
let find_key r c =
  let found = ref 0 in
  for i = 0 to nkeys () - 1 do
    let k = key i in
    if k.kr = r && k.kc <= c && c < k.kc + k.kw then found := i
  done;
  !found

let move j =
  let k = key !sel in
  let old = !sel in
  if j land 1 <> 0 then begin sel := find_key k.kr (if k.kc = 0 then 9 else k.kc - 1); want := (key !sel).kc end
  else if j land 16 <> 0 then begin sel := find_key k.kr (if k.kc + k.kw >= 10 then 0 else k.kc + k.kw); want := (key !sel).kc end
  else if j land 2 <> 0 then sel := find_key (if k.kr = 0 then 5 else k.kr - 1) !want
  else if j land 8 <> 0 then sel := find_key (if k.kr = 5 then 0 else k.kr + 1) !want;
  if !sel <> old then begin draw_key old false; draw_key !sel true end

let set_page p =
  let k = key !sel in
  page := p; sel := find_key k.kr k.kc; draw_keyboard ()

(* the line being typed, and the one before *)
let typed = create_bytes 120
let typed_len = ref 0
let last = create_bytes 120
let last_len = ref 0
let type_char ch =
  if !typed_len < 120 then begin
    show_cursor false; bytes_set typed !typed_len (char_of_int ch); typed_len := !typed_len + 1;
    fg := 2; tput ch; show_cursor true
  end
let type_string s = for i = 0 to string_length s - 1 do type_char (int_of_char (string_get s i)) done
let delete () =
  if !typed_len > 0 then begin
    show_cursor false; typed_len := !typed_len - 1;
    (if !ccol = 0 then begin crow := !crow - 1; ccol := t_cols - 1 end else ccol := !ccol - 1);
    bytes_set scr (!crow * 20 + !ccol) ' '; rect (8 * !ccol) (8 * !crow) 8 8 0;
    show_cursor true
  end

let prompt () = fg := 3; puts "# "; fg := 2; show_cursor true

let enter () =
  show_cursor false; tput 10;
  for i = 0 to !typed_len - 1 do bytes_set last i (bytes_get typed i) done;
  last_len := !typed_len;
  for i = 0 to !typed_len - 1 do bytes_set !line i (bytes_get typed i) done;
  line_len := !typed_len; typed_len := 0;
  fg := 7;
  io_write leds 1;
  evaluate_line ();
  io_write leds 0;
  line_len := 0;
  if !ccol <> 0 then tput 10;
  prompt ()

let activate () =
  let k = key !sel in
  match k.kact with
  | 0 -> type_char k.kch
  | 1 -> type_string k.klab; type_char 32; set_page 0
  | 2 -> type_string k.klab; set_page 0
  | 3 -> type_char 32
  | 4 -> delete ()
  | 5 -> enter ()
  | 7 -> for i = 0 to !last_len - 1 do type_char (int_of_char (bytes_get last i)) done; set_page 0
  | _ -> set_page (1 - !page)

(* ==== MAIN ==== *)
let () =
  set_palette ();
  io_write 3 0; io_write 4 0;
  rect 0 0 160 64 0; rect 0 64 160 64 0;
  t_clear ();
  fg := 4; puts "MINI-ML COMPILER"; newline ();
  fg := 3;
  if not_b (find_doorway ()) then puts "no doorway!\n"
  else begin
    let pre (src : string) =
      let n = string_length src in
      for k = 0 to n - 1 do bytes_set !line k (string_get src k) done;
      line_len := n; quiet := true; evaluate_line (); quiet := false; line_len := 0 in
    pre "external String.length : string -> int = \"%string_length\"";
    pre "external Array.make : int -> 'a -> 'a array = \"caml_make_vect\"";
    pre "external Array.length : 'a array -> int = \"%array_length\"";
    pre "external Array.get : 'a array -> int -> 'a = \"%array_safe_get\"";
    puts "code at "; put_int !cp; newline ()
  end;
  draw_keyboard ();
  prompt ();
  let prev = ref 0 and held = ref 0 in
  while true do
    wait_frame ();
    let j = joystick () in
    if j land 4 <> 0 then begin
      (if !prev land 4 = 0 then activate ());
      held := 0
    end else if j <> 0 then begin
      held := !held + 1;
      if !held = 3 || (!held > 15 && (!held - 15) mod 3 = 0) then move j
    end else held := 0;
    prev := j
  done
(* ==== END MAIN ==== *)
