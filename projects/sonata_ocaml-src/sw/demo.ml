(* demo.ml: OCaml on the Sonata board, run by the bytecode processor (ocaml4142_vm_rtl) with no CPU and no
   operating system.  A menu of three demos, chosen with the joystick:

     HELLO       text on the console (output_char draws on the screen), with a few timed sums
     LIFE        Conway's Game of Life on a 40 x 32 torus; up reseeds, the LEDs count generations
     MANDELBROT  in doubles, on the floating-point unit; up/down zoom, left/right pan

   A press goes back to the menu.  Compiled with -nopervasives: everything a program uses is declared here.
   The I/O space (vm_io_read / vm_io_write) is ocaml_sonata.sv's. *)

(* ---------------------------------------------------------------- the language *)
type out_channel
external ( = ) : int -> int -> bool = "%equal"
external ( <> ) : int -> int -> bool = "%notequal"
external ( < ) : int -> int -> bool = "%lessthan"
external ( > ) : int -> int -> bool = "%greaterthan"
external ( <= ) : int -> int -> bool = "%lessequal"
external ( >= ) : int -> int -> bool = "%greaterequal"
external ( && ) : bool -> bool -> bool = "%sequand"
external ( || ) : bool -> bool -> bool = "%sequor"
external not : bool -> bool = "%boolnot"
external ( ~- ) : int -> int = "%negint"
external ( + ) : int -> int -> int = "%addint"
external ( - ) : int -> int -> int = "%subint"
external ( * ) : int -> int -> int = "%mulint"
external ( / ) : int -> int -> int = "%divint"
external ( mod ) : int -> int -> int = "%modint"
external ( land ) : int -> int -> int = "%andint"
external ( lor ) : int -> int -> int = "%orint"
external ( lxor ) : int -> int -> int = "%xorint"
external ( lsl ) : int -> int -> int = "%lslint"
external ( lsr ) : int -> int -> int = "%lsrint"
external ignore : 'a -> unit = "%ignore"
external ( |> ) : 'a -> ('a -> 'b) -> 'b = "%revapply"

type 'a ref = { mutable contents : 'a }
external ref : 'a -> 'a ref = "%makemutable"
external ( ! ) : 'a ref -> 'a = "%field0"
external ( := ) : 'a ref -> 'a -> unit = "%setfield0"
external incr : int ref -> unit = "%incr"

external ( +. ) : float -> float -> float = "caml_add_float" "%addfloat"
external ( -. ) : float -> float -> float = "caml_sub_float" "%subfloat"
external ( *. ) : float -> float -> float = "caml_mul_float" "%mulfloat"
external ( /. ) : float -> float -> float = "caml_div_float" "%divfloat"
external sqrt : float -> float = "caml_sqrt_float" "%sqrtfloat"
external float_of_int : int -> float = "caml_float_of_int" "%floatofint"
external int_of_float : float -> int = "caml_int_of_float" "%intoffloat"
external ( <. ) : float -> float -> bool = "caml_lt_float" "%lessthan"

external string_length : string -> int = "%string_length"
external string_get : string -> int -> char = "%string_unsafe_get"
external int_of_char : char -> int = "%identity"
external char_of_int : int -> char = "%identity"
external make_vect : int -> int -> int array = "caml_make_vect"
external aget : int array -> int -> int = "%array_unsafe_get"
external aset : int array -> int -> int -> unit = "%array_unsafe_set"

external output_char : out_channel -> char -> unit = "caml_ml_output_char"
external open_descriptor_out : int -> out_channel = "caml_ml_open_descriptor_out"
external io_read : int -> int = "vm_io_read"
external io_write : int -> int -> unit = "vm_io_write"

let stdout = open_descriptor_out 1
let print_char c = output_char stdout c
let print_string s = for i = 0 to string_length s - 1 do print_char (string_get s i) done
let rec print_int n =
  if n < 0 then begin print_char '-'; print_int (- n) end
  else begin
    if n >= 10 then print_int (n / 10);
    print_char (char_of_int (48 + n mod 10))
  end

(* ---------------------------------------------------------------- the board *)
let leds v = io_write 0 v
let joystick () = io_read 1                 (* 1 left, 2 up, 4 press, 8 down, 16 right *)
let ms () = io_read 2
let frames () = io_read 3
let show b = io_write 3 b                   (* the buffer shown, from the next frame *)
let draw_to b = io_write 4 b                (* the buffer drawn in *)
let colour c = io_write 5 c
let paper c = io_write 6 c                  (* behind text; 16 is none *)
let plot x y = io_write 7 (x lor (y lsl 8))
let rect x y w h c = colour c; io_write 8 (x lor (y lsl 8)); io_write 9 (w lor (h lsl 8))
let at x y = io_write 10 (x lor (y lsl 8))
let palette i rgb565 = io_write (16 + i) rgb565

let js_left = 1 and js_up = 2 and js_press = 4 and js_down = 8 and js_right = 16

let wait_frame () = let f = frames () in while frames () = f do () done

(* Wait for the stick to be let go, then for a push, and say which.  Pressing the stick down often tilts it a
   little first, so a push is read for up to four frames (about 0.12 s) after it begins, until the stick is let go,, and a press among them wins
   over the direction it started with. *)
let rec released () = if joystick () <> 0 then begin wait_frame (); released () end
let rec pushed () =
  let j = joystick () in
  if j = 0 then begin wait_frame (); pushed () end
  else begin
    let seen = ref j and n = ref 0 and last = ref j in
    while !n < 4 && !last <> 0 do wait_frame (); last := joystick (); seen := !seen lor !last; incr n done;
    if !seen land js_press <> 0 then js_press else j
  end
let next_push () = released (); pushed ()

(* Text at a place, in a colour, on no paper. *)
let text x y c s = at x y; colour c; paper 16; print_string s

(* The colours.  0 black, 1 navy, 2 white, 3 grey, 4 yellow, 5 orange, 6 green, 7 cyan, then 8-15 the
   Mandelbrot's bands. *)
let rgb r g b = ((r lsr 3) lsl 11) lor ((g lsr 2) lsl 5) lor (b lsr 3)
let base = [| rgb 0 0 0; rgb 20 28 60; rgb 240 240 232; rgb 120 124 140;
              rgb 250 210 60; rgb 240 130 40; rgb 90 200 90; rgb 80 200 230 |]
let bands = [| rgb 30 20 80; rgb 60 30 140; rgb 120 40 170; rgb 190 60 150;
               rgb 240 100 90; rgb 250 160 60; rgb 250 220 120; rgb 255 255 220 |]
let set_palette () =
  for i = 0 to 7 do palette i (aget base i); palette (8 + i) (aget bands i) done

(* A rectangle is at most 127 rows high (its height is 7 bits), so the screen is cleared in two halves. *)
let clear c = rect 0 0 160 64 c; rect 0 64 160 64 c

(* ---------------------------------------------------------------- random numbers *)
let seed = make_vect 1 12345
let random n =
  let s = (aget seed 0 * 69069 + 1) land 0x3fffffff in
  aset seed 0 s; (s lsr 8) mod n

(* ---------------------------------------------------------------- hello *)
let rec fib n = if n < 2 then n else fib (n - 1) + fib (n - 2)

let primes_below n =
  let sieve = make_vect n 1 in
  let count = ref 0 in
  for i = 2 to n - 1 do
    if aget sieve i = 1 then begin
      incr count;
      let j = ref (i * i) in
      while !j < n do aset sieve !j 0; j := !j + i done
    end
  done;
  !count

let rec range a b = if a > b then [] else a :: range (a + 1) b
let rec sum = function [] -> 0 | x :: r -> x + sum r
let rec map f = function [] -> [] | x :: r -> let y = f x in y :: map f r

(* x to six places, from the integer part and the millionths *)
let print_float6 x =
  let m = int_of_float (x *. 1000000.0 +. 0.5) in
  print_int (m / 1000000); print_char '.';
  let f = m mod 1000000 in
  let rec pad d = if d > 1 then begin (if f < d then print_char '0'); pad (d / 10) end in
  pad 100000; print_int f

let rec digits n = if n < 10 then 1 else 1 + digits (n / 10)

(* A label, what f prints, and on the right of the line how long f took.  20 columns of 8 pixels. *)
let timed label f =
  colour 3; print_string label; colour 2;
  let t0 = ms () in
  f ();
  let t = ms () - t0 in
  let y = io_read 10 lsr 8 in
  at (160 - 8 * (digits t + 2)) y; colour 3; print_int t; print_string "MS\n"

let hello () =
  draw_to 0; show 0; clear 1; at 0 0; colour 4; paper 16;
  print_string "OCAML ON SONATA\n"; colour 3;
  print_string "BYTECODE IN RTL\n\n";
  timed "FIB 20 " (fun () -> print_int (fib 20));
  timed "PRIMES<5K " (fun () -> print_int (primes_below 5000));
  timed "SUM 1-500 " (fun () -> print_int (sum (range 1 500)));
  timed "SQUARES " (fun () -> print_int (sum (map (fun x -> x * x) (range 1 200))));
  timed "SQRT 2 " (fun () -> print_float6 (sqrt 2.0));
  let pi = ref 0.0 and sign = ref 1.0 in
  timed "PI " (fun () ->
    for k = 0 to 499 do
      pi := !pi +. !sign *. 4.0 /. float_of_int (2 * k + 1);
      sign := 0.0 -. !sign
    done;
    print_float6 !pi);
  colour 6; print_string "\nPRESS FOR MENU";
  ignore (next_push ())

(* ---------------------------------------------------------------- life *)
let cols = 40 and rows = 32

let life () =
  draw_to 0; show 0; clear 0;
  let a = make_vect (cols * rows) 0 and b = make_vect (cols * rows) 0 in
  let seed_board () =
    clear 0;
    for i = 0 to cols * rows - 1 do
      let v = if random 100 < 30 then 1 else 0 in
      aset a i v; aset b i 0;
      if v = 1 then rect (4 * (i mod cols)) (4 * (i / cols)) 3 3 6
    done in
  aset seed 0 (aget seed 0 + ms ());
  released (); seed_board ();
  let gen = ref 0 and cur = ref a and nxt = ref b and go = ref true in
  while !go do
    let c = !cur and n = !nxt in
    for y = 0 to rows - 1 do
      let up = (if y = 0 then rows - 1 else y - 1) * cols
      and mid = y * cols
      and dn = (if y = rows - 1 then 0 else y + 1) * cols in
      for x = 0 to cols - 1 do
        let l = if x = 0 then cols - 1 else x - 1 and r = if x = cols - 1 then 0 else x + 1 in
        let k = aget c (up + l) + aget c (up + x) + aget c (up + r)
                + aget c (mid + l) + aget c (mid + r)
                + aget c (dn + l) + aget c (dn + x) + aget c (dn + r) in
        let was = aget c (mid + x) in
        let v = if k = 3 || (k = 2 && was = 1) then 1 else 0 in
        aset n (mid + x) v;
        if v <> was then rect (4 * x) (4 * y) 3 3 (if v = 1 then 6 else 0)
      done
    done;
    cur := n; nxt := c;
    incr gen; leds !gen;
    let j = joystick () in
    if j land js_press <> 0 then go := false
    else if j land js_up <> 0 then begin seed_board (); released () end
  done;
  leds 0

(* ---------------------------------------------------------------- mandelbrot *)
let mandel_max = 40

let mandelbrot () =
  let cx = ref (-0.6) and cy = ref 0.0 and scale = ref (3.0 /. 160.0) and go = ref true in
  while !go do
    draw_to 0; show 0;
    let t0 = ms () and quit = ref false and y = ref 0 in
    while !y < 128 && not !quit do
      let ci = !cy +. float_of_int (!y - 64) *. !scale in
      for x = 0 to 159 do
        let cr = !cx +. float_of_int (x - 80) *. !scale in
        let zr = ref 0.0 and zi = ref 0.0 and i = ref 0 in
        let zr2 = ref 0.0 and zi2 = ref 0.0 in
        while !i < mandel_max && !zr2 +. !zi2 <. 4.0 do
          zi := 2.0 *. !zr *. !zi +. ci;
          zr := !zr2 -. !zi2 +. cr;
          zr2 := !zr *. !zr; zi2 := !zi *. !zi;
          incr i
        done;
        colour (if !i = mandel_max then 0 else 8 + (!i land 7));
        plot x !y
      done;
      leds (1 lsl (!y / 16));
      if joystick () land js_press <> 0 then quit := true;
      incr y
    done;
    leds 0;
    if !quit then go := false
    else begin
      rect 0 120 160 8 1;
      text 0 120 2 "";
      let t = ms () - t0 in
      print_int (t / 1000); print_string "."; print_int (t / 100 mod 10);
      print_string "S ^V ZOOM <> PAN";
      let j = next_push () in
      if j land js_press <> 0 then go := false
      else if j land js_up <> 0 then scale := !scale *. 0.5
      else if j land js_down <> 0 then scale := !scale *. 2.0
      else if j land js_left <> 0 then cx := !cx -. 40.0 *. !scale
      else if j land js_right <> 0 then cx := !cx +. 40.0 *. !scale
    end
  done

(* ---------------------------------------------------------------- keyboard *)
(* A terminal on the top 9 lines and a keyboard on the bottom 6 rows, typed with the joystick: a try at what a
   machine such as the HP 2000's BASIC would be like to use from the board alone.  Two pages of keys: digits,
   letters and symbols, and whole BASIC words.  A word key types the word and a space and goes back to the letters;
   RUN, LIST, SCR, BYE and the log-in press RETURN themselves.  Behind it, just enough of a BASIC to make the typing
   real: numbered lines are kept, LIST lists them, SCR clears them, RUN prints what their PRINT "..." would, and BYE
   goes back to the menu. *)
type key = { kr : int; kc : int; kw : int; kch : int; klab : string; kact : int }
(* kact: 0 a character (kch), 1 a word, 2 a command (the word, then RETURN), 3 space, 4 delete, 5 RETURN, 6 page *)
external make_keys : int -> key -> key array = "caml_make_vect"
external kget : key array -> int -> key = "%array_unsafe_get"
external kset : key array -> int -> key -> unit = "%array_unsafe_set"
external make_rows : int -> int array -> int array array = "caml_make_vect"
external rget : int array array -> int -> int array = "%array_unsafe_get"
external rset : int array array -> int -> int array -> unit = "%array_unsafe_set"

let t_cols = 20 and t_rows = 9
let scr = make_vect (20 * 9) 32 and scrc = make_vect (20 * 9) 2
let crow = ref 0 and ccol = ref 0

let show_cursor on = rect (8 * !ccol) (8 * !crow + 7) 8 1 (if on then 4 else 0)

let redraw_text () =
  rect 0 0 160 72 0; paper 16;
  for r = 0 to t_rows - 1 do
    for c = 0 to t_cols - 1 do
      let ch = aget scr (r * 20 + c) in
      if ch <> 32 then begin at (8 * c) (8 * r); colour (aget scrc (r * 20 + c)); print_char (char_of_int ch) end
    done
  done

let newline () =
  ccol := 0;
  if !crow = t_rows - 1 then begin
    for i = 0 to 20 * 8 - 1 do aset scr i (aget scr (i + 20)); aset scrc i (aget scrc (i + 20)) done;
    for i = 20 * 8 to 20 * 9 - 1 do aset scr i 32 done;
    redraw_text ()
  end else incr crow

(* a character on the terminal; a full line moves on at once *)
let tput fg ch =
  if ch = 10 then newline ()
  else begin
    aset scr (!crow * 20 + !ccol) ch; aset scrc (!crow * 20 + !ccol) fg;
    at (8 * !ccol) (8 * !crow); colour fg; paper 0; print_char (char_of_int ch);
    incr ccol;
    if !ccol = t_cols then newline ()
  end
let tputs fg s = for i = 0 to string_length s - 1 do tput fg (int_of_char (string_get s i)) done
let rec tint fg n = if n >= 10 then tint fg (n / 10); tput fg (48 + n mod 10)

(* the line being typed *)
let line = make_vect 80 0 and line_len = ref 0
let type_char ch =
  if !line_len < 72 then begin
    show_cursor false; aset line !line_len ch; incr line_len; tput 2 ch; show_cursor true
  end
let delete () =
  if !line_len > 0 then begin
    show_cursor false; line_len := !line_len - 1;
    if !ccol = 0 then begin crow := !crow - 1; ccol := t_cols - 1 end else ccol := !ccol - 1;
    aset scr (!crow * 20 + !ccol) 32; rect (8 * !ccol) (8 * !crow) 8 8 0;
    show_cursor true
  end

(* is the typed line s (as a whole, or at its start)? *)
let line_has s whole =
  let n = string_length s in
  if n > !line_len || (whole && n <> !line_len) then false
  else begin
    let ok = ref true in
    for i = 0 to n - 1 do if aget line i <> int_of_char (string_get s i) then ok := false done;
    !ok
  end

(* the program: up to 40 numbered lines, in order; a line's text is an array with its length first *)
let pnum = make_vect 40 0 and ptext = make_rows 40 [||] and pcount = ref 0

let store () =
  let i = ref 0 and n = ref 0 in
  while !i < !line_len && aget line !i >= 48 && aget line !i <= 57 do n := !n * 10 + aget line !i - 48; incr i done;
  if !i < !line_len && aget line !i = 32 then incr i;
  let body = make_vect (!line_len - !i + 1) 0 in
  aset body 0 (!line_len - !i);
  for k = !i to !line_len - 1 do aset body (k - !i + 1) (aget line k) done;
  let at_k = ref 0 in
  while !at_k < !pcount && aget pnum !at_k < !n do incr at_k done;
  let k = !at_k in
  if k < !pcount && aget pnum k = !n then begin
    if aget body 0 = 0 then begin   (* a number alone deletes its line *)
      for m = k to !pcount - 2 do aset pnum m (aget pnum (m + 1)); rset ptext m (rget ptext (m + 1)) done;
      pcount := !pcount - 1
    end else rset ptext k body
  end else if aget body 0 > 0 && !pcount < 40 then begin
    for m = !pcount downto k + 1 do aset pnum m (aget pnum (m - 1)); rset ptext m (rget ptext (m - 1)) done;
    aset pnum k !n; rset ptext k body; incr pcount
  end

let list_program () =
  for k = 0 to !pcount - 1 do
    let b = rget ptext k in
    tint 6 (aget pnum k); tput 6 32;
    for m = 1 to aget b 0 do tput 6 (aget b m) done;
    tput 6 10
  done

let run_program () =
  for k = 0 to !pcount - 1 do
    let b = rget ptext k in
    let n = aget b 0 in
    if n >= 5 && aget b 1 = 80 && aget b 2 = 82 && aget b 3 = 73 && aget b 4 = 78 && aget b 5 = 84 then begin
      for m = 6 to n do let c = aget b m in if c <> 34 then tput 7 c done;   (* PRINT, its quotes left out *)
      tput 7 10
    end
  done;
  tputs 6 "DONE\n"

let kb_go = ref true
let execute () =
  if !line_len = 0 then ()
  else if aget line 0 >= 48 && aget line 0 <= 57 then store ()
  else if line_has "LIST" true then list_program ()
  else if line_has "RUN" true then run_program ()
  else if line_has "SCR" true then begin pcount := 0; tputs 6 "READY\n" end
  else if line_has "BYE" true then kb_go := false
  else if line_has "HELLO-" false then tputs 6 "READY\n"
  else tputs 5 "WHAT?\n"

let enter () =
  show_cursor false; tput 2 10; execute (); line_len := 0; show_cursor true

(* the two pages of keys *)
let mk r c w ch lab act = { kr = r; kc = c; kw = w; kch = ch; klab = lab; kact = act }
let blank = mk 0 0 1 32 "" 0
let letters =
  let k = make_keys 54 blank in
  let n = ref 0 in
  for r = 0 to 4 do
    let s = (match r with 0 -> "1234567890" | 1 -> "QWERTYUIOP" | 2 -> "ASDFGHJKL," | 3 -> "ZXCVBNM.\";" | _ -> "+-*/=()<>:") in
    for c = 0 to 9 do kset k !n (mk r c 1 (int_of_char (string_get s c)) "" 0); incr n done
  done;
  kset k 50 (mk 5 0 2 0 "WORD" 6); kset k 51 (mk 5 2 3 0 "SPACE" 3);
  kset k 52 (mk 5 5 2 0 "DEL" 4); kset k 53 (mk 5 7 3 0 "RETURN" 5);
  k
let words =
  let k = make_keys 22 blank in
  let put i r c w lab act = kset k i (mk r c w 0 lab act) in
  put 0 0 0 10 "HELLO-A001,PW,1" 2;
  put 1 1 0 3 "PRINT" 1; put 2 1 3 2 "LET" 1; put 3 1 5 3 "GOTO" 1; put 4 1 8 2 "END" 1;
  put 5 2 0 2 "IF" 1; put 6 2 2 3 "THEN" 1; put 7 2 5 3 "INPUT" 1; put 8 2 8 2 "REM" 1;
  put 9 3 0 2 "FOR" 1; put 10 3 2 2 "TO" 1; put 11 3 4 3 "NEXT" 1; put 12 3 7 3 "STEP" 1;
  put 13 4 0 2 "RUN" 2; put 14 4 2 2 "LIST" 2; put 15 4 4 2 "SCR" 2; put 16 4 6 2 "BYE" 2; put 17 4 8 2 "STOP" 1;
  put 18 5 0 2 " ABC" 6; put 19 5 2 3 "SPACE" 3; put 20 5 5 2 "DEL" 4; put 21 5 7 3 "RETURN" 5;
  k
let page = ref 0 and sel = ref 0 and want = ref 0
let keys () = if !page = 0 then letters else words
let nkeys () = if !page = 0 then 54 else 22

let draw_key i on =
  let k = kget (keys ()) i in
  let x = 16 * k.kc and y = 74 + 9 * k.kr and w = 16 * k.kw - 1 in
  rect x y w 8 (if on then 4 else 1);
  let n = if k.kch <> 0 then 1 else string_length k.klab in
  at (x + (w + 1 - 8 * n) / 2) y; paper 16;
  colour (if on then 0 else if k.kact <> 0 then 7 else 2);
  if k.kch <> 0 then print_char (char_of_int k.kch) else print_string k.klab

let draw_keyboard () =
  rect 0 72 160 56 0;
  for i = 0 to nkeys () - 1 do draw_key i (i = !sel) done

(* the key of a row that covers a column (or the row's last) *)
let find_key r c =
  let found = ref (-1) in
  for i = 0 to nkeys () - 1 do
    let k = kget (keys ()) i in
    if k.kr = r && k.kc <= c && c < k.kc + k.kw then found := i
  done;
  if !found < 0 then 0 else !found

let move j =
  let k = kget (keys ()) !sel in
  let old = !sel in
  if j land js_left <> 0 then begin
    sel := find_key k.kr (if k.kc = 0 then 9 else k.kc - 1); want := (kget (keys ()) !sel).kc
  end else if j land js_right <> 0 then begin
    sel := find_key k.kr (if k.kc + k.kw >= 10 then 0 else k.kc + k.kw); want := (kget (keys ()) !sel).kc
  end else if j land js_up <> 0 then sel := find_key (if k.kr = 0 then 5 else k.kr - 1) !want
  else if j land js_down <> 0 then sel := find_key (if k.kr = 5 then 0 else k.kr + 1) !want;
  if !sel <> old then begin draw_key old false; draw_key !sel true end

let set_page p =
  let k = kget (keys ()) !sel in
  page := p; sel := find_key k.kr k.kc; draw_keyboard ()

let activate () =
  let k = kget (keys ()) !sel in
  match k.kact with
  | 0 -> type_char k.kch
  | 1 -> for i = 0 to string_length k.klab - 1 do type_char (int_of_char (string_get k.klab i)) done;
         type_char 32; set_page 0
  | 2 -> for i = 0 to string_length k.klab - 1 do type_char (int_of_char (string_get k.klab i)) done;
         enter (); set_page 0
  | 3 -> type_char 32
  | 4 -> delete ()
  | 5 -> enter ()
  | _ -> set_page (1 - !page)

let keyboard () =
  draw_to 0; show 0; clear 0;
  for i = 0 to 20 * 9 - 1 do aset scr i 32 done;
  crow := 0; ccol := 0; line_len := 0; page := 0; sel := 0; want := 0; kb_go := true;
  tputs 4 "SONATA KEYBOARD\n"; tputs 3 "BYE TO LEAVE\n";
  show_cursor true; draw_keyboard ();
  released ();
  (* a press types the key; a direction moves after two frames held (so the tilt that starts a press does
     not), then repeats every third frame after half a second *)
  let prev = ref 0 and held = ref 0 in
  while !kb_go do
    wait_frame ();
    let j = joystick () in
    if j land js_press <> 0 then begin
      if !prev land js_press = 0 then activate ();
      held := 0
    end else if j <> 0 then begin
      incr held;
      if !held = 3 || (!held > 15 && (!held - 15) mod 3 = 0) then move j
    end else held := 0;
    prev := j
  done;
  released ()

(* ---------------------------------------------------------------- the menu *)
let menu_screen sel =
  draw_to 1; clear 1;
  rect 0 0 160 20 0;
  text 24 6 4 "OCAML ON SONATA";
  for i = 0 to 3 do
    if i = sel then rect 16 (28 + 17 * i) 128 14 3;
    text 28 (31 + 17 * i) (if i = sel then 4 else 2)
      (if i = 0 then "HELLO" else if i = 1 then "LIFE" else if i = 2 then "MANDELBROT" else "KEYBOARD")
  done;
  text 4 104 3 "BYTECODE PROCESSOR";
  text 4 114 3 "AND FPU IN THE FPGA";
  show 1; wait_frame (); wait_frame ()

let () =
  set_palette ();
  let sel = ref 0 in
  while true do
    menu_screen !sel;
    let j = next_push () in
    if j land js_up <> 0 then sel := (!sel + 3) mod 4
    else if j land js_down <> 0 then sel := (!sel + 1) mod 4
    else if j land js_press <> 0 then begin
      released ();
      if !sel = 0 then hello () else if !sel = 1 then life () else if !sel = 2 then mandelbrot () else keyboard ()
    end
  done
