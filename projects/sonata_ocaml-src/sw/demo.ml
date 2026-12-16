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

(* ---------------------------------------------------------------- the menu *)
let menu_screen sel =
  draw_to 1; clear 1;
  rect 0 0 160 20 0;
  text 24 6 4 "OCAML ON SONATA";
  for i = 0 to 2 do
    if i = sel then rect 16 (36 + 18 * i) 128 14 3;
    text 28 (39 + 18 * i) (if i = sel then 4 else 2) (if i = 0 then "HELLO" else if i = 1 then "LIFE" else "MANDELBROT")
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
    if j land js_up <> 0 then sel := (!sel + 2) mod 3
    else if j land js_down <> 0 then sel := (!sel + 1) mod 3
    else if j land js_press <> 0 then begin
      released ();
      if !sel = 0 then hello () else if !sel = 1 then life () else mandelbrot ()
    end
  done
