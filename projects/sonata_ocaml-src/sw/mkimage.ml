(* mkimage prog.bc out_code.hex out_data.hex
   An OCaml 4.14 bytecode executable as the two ROMs of the Sonata design (ocaml_sonata.sv):

     out_code.hex  its CODE section, a 32-bit word a line
     out_data.hex  three words -- heap words H, globals G, code words C -- then the H words of the heap the VM
                   starts with (the structured constants) and the G words of its globals

   The design reads the three sizes from the data ROM at reset, so a new program goes into a built bitstream
   by replacing the two ROMs' contents (the project's image step).

   From the bytecode repository's tools/bc2image.ml (branch synthesis, 4bc167f), which lays the DATA section
   out in the VM's heap format; the code section and the combined data image are added here.

   VM value format (ocaml4142_vm_rtl.sv): 32-bit words; ints are 2n+1; a pointer is (index of the block's
   header) << 2; a header is {wosize[31:16], color[15:8], tag[7:0]}.  Strings pack their bytes little-endian
   into words, the last byte giving the padding, as OCaml does. *)
let read_file path =
  let ic = open_in_bin path in
  let s = really_input_string ic (in_channel_length ic) in
  close_in ic; s

let be32 s off =
  (Char.code s.[off] lsl 24) lor (Char.code s.[off + 1] lsl 16)
  lor (Char.code s.[off + 2] lsl 8) lor Char.code s.[off + 3]

(* The section table sits before the 16-byte trailer; sections are laid out
   in table order and end where the table starts. *)
let section file name =
  let len = String.length file in
  let nsec = be32 file (len - 16) in
  let table = len - 16 - 8 * nsec in
  let descs = List.init nsec (fun i ->
    String.sub file (table + 8 * i) 4, be32 file (table + 8 * i + 4)) in
  let total = List.fold_left (fun acc (_, n) -> acc + n) 0 descs in
  let rec find pos = function
    | [] -> failwith ("no " ^ name ^ " section")
    | (n, size) :: rest -> if n = name then String.sub file pos size else find (pos + size) rest in
  find (table - total) descs

let heap_words = ref 0
let words : int array ref = ref (Array.make 1024 0)
let emit w =
  if !heap_words >= Array.length !words then
    words := Array.append !words (Array.make (Array.length !words) 0);
  !words.(!heap_words) <- w land 0xFFFFFFFF;
  incr heap_words;
  !heap_words - 1

(* The VM's ints are 31 bits: a wider constant wraps, as the VM's own
   arithmetic would, with a warning. *)
let val_int n =
  if n < -(1 lsl 30) || n >= 1 lsl 30 then
    Printf.eprintf "bc2image: warning: integer %d wraps to 31 bits\n" n;
  ((n lsl 1) lor 1) land 0xFFFFFFFF

let header wosize tag =
  if wosize > 0xFFFF then failwith "block too large for a 16-bit wosize";
  (wosize lsl 16) lor tag

(* Blocks are shared by physical identity, as the marshaller shared them. *)
let placed : (Obj.t * int) list ref = ref []

let rec place (v : Obj.t) : int =
  if Obj.is_int v then val_int (Obj.obj v : int)
  else match List.assq_opt v !placed with
    | Some idx -> idx lsl 2
    | None ->
      let tag = Obj.tag v in
      if tag = Obj.string_tag then begin
        let s : string = Obj.obj v in
        let len = String.length s in
        let nwords = len / 4 + 1 in
        let idx = emit (header nwords tag) in
        placed := (v, idx) :: !placed;
        let byte i =
          if i < len then Char.code s.[i]
          else if i = 4 * nwords - 1 then 4 * nwords - 1 - len
          else 0 in
        for w = 0 to nwords - 1 do
          ignore (emit (byte (4 * w) lor (byte (4 * w + 1) lsl 8)
                        lor (byte (4 * w + 2) lsl 16) lor (byte (4 * w + 3) lsl 24)))
        done;
        idx lsl 2
      end else if tag < Obj.no_scan_tag then begin
        let size = Obj.size v in
        let idx = emit (header size tag) in
        placed := (v, idx) :: !placed;
        let first = !heap_words in
        for _ = 1 to size do ignore (emit 0) done;
        for i = 0 to size - 1 do
          let f = place (Obj.field v i) in
          !words.(first + i) <- f
        done;
        idx lsl 2
      end else if tag = Obj.double_tag then begin
        (* A double is one word on this host and two on the processor, so it
           is written out as its bits, low half first: the box the hardware
           reads is field 0 = low, field 1 = high. *)
        let bits = Int64.bits_of_float (Obj.magic v : float) in
        let idx = emit (header 2 tag) in
        placed := (v, idx) :: !placed;
        ignore (emit (Int64.to_int (Int64.logand bits 0xFFFFFFFFL)));
        ignore (emit (Int64.to_int (Int64.logand (Int64.shift_right_logical bits 32) 0xFFFFFFFFL)));
        idx lsl 2
      end else if tag = Obj.double_array_tag then begin
        let a : float array = Obj.magic v in
        let n = Array.length a in
        let idx = emit (header (2 * n) tag) in
        placed := (v, idx) :: !placed;
        Array.iter (fun x ->
            let bits = Int64.bits_of_float x in
            ignore (emit (Int64.to_int (Int64.logand bits 0xFFFFFFFFL)));
            ignore (emit (Int64.to_int (Int64.logand (Int64.shift_right_logical bits 32) 0xFFFFFFFFL))))
          a;
        idx lsl 2
      end else failwith (Printf.sprintf "unsupported constant with tag %d" tag)

let le32 s off =
  Char.code s.[off] lor (Char.code s.[off + 1] lsl 8)
  lor (Char.code s.[off + 2] lsl 16) lor (Char.code s.[off + 3] lsl 24)

let () =
  let file = read_file Sys.argv.(1) in
  let code = section file "CODE" in
  let ncode = String.length code / 4 in
  let globals : Obj.t = Marshal.from_string (section file "DATA") 0 in
  let nglobals = Obj.size globals in
  let g = Array.init nglobals (fun i -> place (Obj.field globals i)) in
  let oc = open_out Sys.argv.(2) in
  for i = 0 to ncode - 1 do Printf.fprintf oc "%08x\n" (le32 code (4 * i)) done;
  close_out oc;
  let oc = open_out Sys.argv.(3) in
  Printf.fprintf oc "%08x\n%08x\n%08x\n" !heap_words nglobals ncode;
  for i = 0 to !heap_words - 1 do Printf.fprintf oc "%08x\n" !words.(i) done;
  Array.iter (fun w -> Printf.fprintf oc "%08x\n" w) g;
  close_out oc;
  Printf.printf "%s: %d code words, %d heap words, %d globals\n" Sys.argv.(1) ncode !heap_words nglobals
