// OCaml on the lowRISC Sonata board (xc7a50t): the OCaml 4.14 bytecode processor (vm/ocaml4142_vm_rtl.sv) runs a
// program straight from block RAM, with no CPU and no operating system.  Beside it: Berkeley HardFloat as a
// double-precision FPU on the processor's trap port (fpu/), a double-buffered 4-bit framebuffer shown on the board's
// 160x128 LCD, a drawing engine, the joystick, the LEDs and a millisecond timer.
//
// The program is two ROMs, made by sw/build.sh:
//   code ROM  (CODE_HEX)  the bytecode, a 32-bit word per address
//   data ROM  (DATA_HEX)  heap words H, globals G, code words C, then the H heap words and G globals the program
//                         starts with
// At reset a sequencer reads the three sizes and streams the heap and globals into the processor through its load
// port, then lets it go.  Since the sizes come from the ROM, a new program goes into a built bitstream by replacing
// the ROMs' contents (the project's image step): no synthesis, no place and route.
//
// The I/O space, vm_io_read / vm_io_write (address, value), plain integers:
//    0   LEDs (r/w)
//    1   joystick (r): bit 0 left, 1 up, 2 press, 3 down, 4 right, as the screen is seen
//    2   milliseconds since reset (r)
//    3   r: frames sent to the LCD; w: the buffer shown (0/1), taken at the next frame
//    4   w: the buffer drawn in (0/1)
//    5   w: the colour (0..15)
//    6   w: the paper behind text (0..15; 16 or more is none)
//    7   w: plot (x | y << 8) in the colour
//    8   w: a rectangle's corner (x | y << 8);  9  w: its size (w | h << 8, h at most 127), which fills it in the colour
//   10   r/w: the text cursor, in pixels (x | y << 8); a read waits for the console's queued characters
//   11   w: a character at the cursor, which moves on 8
//   12   r: the clock in Hz
//   16 + i  w: palette entry i, RGB565
// With CODE_RAM set, the code memory is a RAM that the program can write, as the ethmin core's is, so a compiler
// running on the processor can put the code it compiles beside its own and run it:
//   0x100c  r/w the program's length in words: a fetch at or past it is out of range
//   0x200000 + 4w + b  r/w byte b of code word w; a write of byte 3 writes the word, with the bytes 0..2 written
//                      just before it
// caml_ml_output_char draws at the cursor too, as a console: 20 columns of the 8x8 font, '\n' moving to the next
// line (clearing it, unless there is no paper) and wrapping from the bottom to the top, '\f' clearing the screen.
// A plot, rectangle or character waits for the engine, so a program never sees it busy.
`default_nettype none
module ocaml_sonata #(
    parameter int unsigned CLK_HZ = 25_000_000,
    parameter              CODE_HEX = "ocaml_code.hex",
    parameter              DATA_HEX = "ocaml_data.hex",
    parameter              CODE_HI_HEX = "",               // with CODE_RAM: code words from 32K up
    parameter int          CODE_AW = 13,   // 8K words of bytecode
    parameter int          CODE_WORDS = 2**CODE_AW,
    parameter bit          CODE_RAM = 1'b0,        // the program can write its code memory (above); CODE_WORDS > 32K
    parameter bit          FB_DOUBLE = 1'b1,       // two frame buffers, or one (buffer numbers are then ignored)
    parameter int          DATA_AW = 11,   // 2K words of constants and globals
    parameter int          STACK_AW = 13,
    parameter int          HEAP_AW = 14,   // two semi-spaces of 8K words
    parameter int          GLOBALS_AW = 10,
    parameter int unsigned LCD_HZ = CLK_HZ
) (
    input  wire       mainClk,
    input  wire       nrst,
    input  wire [4:0] navSw,
    output wire [7:0] usrLed,
    output wire       lcd_rst, lcd_dc, lcd_copi, lcd_clk, lcd_cs, lcd_backlight
);
  wire        clk, rst;
  wire [4:0]  js;
  logic [7:0] led;
  wire        l_rst, l_dc, l_copi, l_clk, l_cs, l_bl;
  sonata_board board (
      .mainClk, .nrst, .navSw, .usrLed, .clk, .rst, .js, .led,
      .l_rst, .l_dc, .l_copi, .l_clk, .l_cs, .l_bl,
      .lcd_rst, .lcd_dc, .lcd_copi, .lcd_clk, .lcd_cs, .lcd_backlight);

  logic sys_rst = 1'b1;
  always_ff @(posedge clk) sys_rst <= rst;

  // ------------------------------------------------------------------ the ROMs
  // With CODE_RAM the code is two memories, 32K words (32 block RAMs a bit wide) and the rest (a few more, 9 bits
  // wide), as one of CODE_WORDS would be mapped to the next power of two; CODE_HEX holds the first 32K words then
  // and CODE_HI_HEX the rest.  The memories a build does not use are a word each and are swept away.
  localparam int HI_WORDS = CODE_RAM ? CODE_WORDS - 32768 : 1;
  localparam int HI_AW = HI_WORDS > 1 ? $clog2(HI_WORDS) : 1;
  logic [31:0] code_rom [CODE_RAM ? 1 : CODE_WORDS];
  logic [31:0] code_lo [CODE_RAM ? 32768 : 1];
  logic [31:0] code_hi [HI_WORDS];
  logic [31:0] data_rom [2**DATA_AW];
  if (CODE_RAM) begin : g_code_init
    initial $readmemh(CODE_HEX, code_lo);
    initial $readmemh(CODE_HI_HEX, code_hi);
  end else begin : g_rom_init
    initial $readmemh(CODE_HEX, code_rom);
  end
  initial $readmemh(DATA_HEX, data_rom);

  // ------------------------------------------------------------------ loading the image
  // The data ROM is read a word a cycle; each word goes to the processor the cycle after its address.
  typedef enum logic [2:0] {L_SIZES, L_HEAP, L_GLOBALS, L_RUN} lstate_t;
  lstate_t            lstate;
  logic [DATA_AW-1:0] d_addr, ld_n;
  logic [31:0]        d_q;
  logic [31:0]        heap_words, globals_words, code_words;
  logic               pw_set;            // 0x100c written: the program's length becomes pw_val
  logic [31:0]        pw_val;
  logic               ld_we, ld_glob, vm_rst;
  logic [HEAP_AW-1:0] ld_addr;
  always_ff @(posedge clk) d_q <= data_rom[d_addr];

  always_ff @(posedge clk) begin
    ld_we <= 1'b0;
    if (sys_rst) begin
      lstate <= L_SIZES; d_addr <= '0; ld_n <= '0; vm_rst <= 1'b1; ld_glob <= 1'b0;
    end else case (lstate)
      L_SIZES: begin  // addresses 0, 1, 2 out; their words back a cycle later
        d_addr <= d_addr + 1'b1;
        if (d_addr == 1) heap_words <= d_q;
        if (d_addr == 2) globals_words <= d_q;
        if (d_addr == 3) begin
          code_words <= d_q; lstate <= L_HEAP; ld_n <= '0; d_addr <= 3;
        end
      end
      L_HEAP:
        if (ld_n == heap_words[DATA_AW-1:0] + 1'b1 || heap_words == 0) begin
          lstate <= L_GLOBALS; ld_n <= '0; d_addr <= 3 + heap_words[DATA_AW-1:0];
        end else begin
          // address 3 + n out this cycle; word n - 1 arrives now
          if (ld_n != 0) begin ld_we <= 1'b1; ld_glob <= 1'b0; ld_addr <= HEAP_AW'(ld_n - 1'b1); end
          d_addr <= d_addr + 1'b1; ld_n <= ld_n + 1'b1;
        end
      L_GLOBALS:
        if (ld_n == globals_words[DATA_AW-1:0] + 1'b1 || globals_words == 0) begin
          lstate <= L_RUN; vm_rst <= 1'b0;
        end else begin
          if (ld_n != 0) begin ld_we <= 1'b1; ld_glob <= 1'b1; ld_addr <= HEAP_AW'(ld_n - 1'b1); end
          d_addr <= d_addr + 1'b1; ld_n <= ld_n + 1'b1;
        end
      default: if (pw_set) code_words <= pw_val;
    endcase
  end
  logic [31:0] ld_data;
  always_ff @(posedge clk) ld_data <= d_q;  // the word that arrived as ld_we was set

  // ------------------------------------------------------------------ the processor
  localparam int VW = 36;
  wire [23:0]   pc;
  wire          trap_valid, halted, oob_hit, putc_valid;
  wire [7:0]    trap_prim, putc_char;
  wire [VW-1:0] trap_arg0, trap_arg1, accu;
  logic         trap_ready;
  logic [VW-1:0] trap_result;

  // Code fetch as the ethmin core's: the ROM's registered word counts while it is for the pc the processor
  // presents; on a hit the next address is fetched at once.
  logic [31:0] code_q;
  logic [23:0] code_q_pc;
  logic        code_q_valid, code_in_range;
  wire         code_valid = code_q_valid && code_q_pc == pc;
  wire [23:0]  fetch_pc = code_valid ? pc + 24'd1 : pc;
  // With CODE_RAM, a second port for the I/O space: a word read each cycle at cb_addr, and a word written.
  logic [CODE_AW-1:0] cb_addr;
  logic [31:0]        cb_q, cb_wd;
  logic               cb_we;
  if (CODE_RAM) begin : g_code_ram
    logic [31:0] q_lo, q_hi, b_lo, b_hi;
    logic        q_sel, b_sel;
    // the port's read and write addresses are the same wire, so the mapper puts them on one block RAM port
    wire [14:0]       lo_a = cb_addr[14:0];
    wire [HI_AW-1:0]  hi_a = cb_addr[HI_AW-1:0];
    wire              lo_we = cb_we && !cb_addr[15], hi_we = cb_we && cb_addr[15];
    always_ff @(posedge clk) begin
      q_lo <= code_lo[fetch_pc[14:0]];
      q_sel <= fetch_pc[15];
      if (lo_we) code_lo[lo_a] <= cb_wd;
      b_lo <= code_lo[lo_a];
      b_sel <= cb_addr[15];
    end
    always_ff @(posedge clk) begin
      q_hi <= code_hi[fetch_pc[HI_AW-1:0]];
      if (hi_we) code_hi[hi_a] <= cb_wd;
      b_hi <= code_hi[hi_a];
    end
    assign code_q = q_sel ? q_hi : q_lo;
    assign cb_q = b_sel ? b_hi : b_lo;
  end else begin : g_code_rom
    always_ff @(posedge clk) code_q <= code_rom[fetch_pc[CODE_AW-1:0]];
    assign cb_q = '0;
  end
  always_ff @(posedge clk) begin
    code_q_pc     <= fetch_pc;
    code_q_valid  <= !vm_rst;
    code_in_range <= fetch_pc < code_words[23:0] && fetch_pc < 24'(CODE_WORDS);
  end

  ocaml4142_vm_rtl #(
      .VALUEW(VW), .DEBUG_TRACE(1'b0), .DEBUG_LETTERS(1'b0),
      .STACK_AW(STACK_AW), .HEAP_AW(HEAP_AW), .GLOBALS_AW(GLOBALS_AW), .EXTERNAL_IMAGE(1'b1)
  ) vm (
      .clk, .reset(vm_rst),
      .pc, .code_rdata(code_in_range ? code_q : 32'hDEADBEEF), .code_valid, .code_oob(!code_in_range),
      .trap_valid, .trap_prim, .trap_arg0, .trap_arg1, .trap_ready, .trap_result,
      .accu, .sp(), .state_out(), .imm(), .nvars(), .offset(), .alloc_wosize(), .alloc_base(), .alloc_tag(),
      .closure_codeptr(), .closure_nvars(), .closure_i(), .opcode_out(), .tos(), .halted, .oob_hit,
      .dbg_accu(), .dbg_env(), .dbg_hp(), .dbg_pc(), .gc_start(),
      .putc_valid, .putc_char, .dbg_gc_active(), .dbg_gc_beat(), .dbg_err(),
      .load_we(ld_we), .load_globals(ld_glob), .load_addr(ld_addr), .load_data({4'b0, ld_data}),
      .image_heap_words(heap_words[HEAP_AW-1:0])
  );

  // ------------------------------------------------------------------ the FPU (as the ethmin core wires it)
  localparam logic [7:0] TRAP_IO_READ = 8'h01, TRAP_IO_WRITE = 8'h02,
                         TRAP_FP_A = 8'h10, TRAP_FP_B = 8'h11, TRAP_FP_EXEC = 8'h12, TRAP_FP_HI = 8'h13;
  logic [63:0] fp_a, fp_b, fp_res;
  logic        fp_start;
  logic [3:0]  fp_op;
  wire         fp_done, fp_flag;
  wire  [63:0] fp_result;
  fpu_hardfloat fpu (
      .clk, .resetn(!vm_rst), .start(fp_start), .op(fp_op), .a(fp_a), .b(fp_b),
      .done(fp_done), .result(fp_result), .flag(fp_flag));
  wire fp_is_cmp = fp_op == 4'd5 || fp_op == 4'd6 || fp_op == 4'd7;

  // ------------------------------------------------------------------ framebuffer and LCD
  // Two buffers of 160 x 128 pixels at 4 bits, addressed {buffer, y, x} (x to 255, so the 96 columns past 159 are
  // never shown: the simplest address, in the same eight block RAMs a packed one would take).
  wire [7:0]  px;
  wire [6:0]  py;
  wire        frame;
  logic       show, show_next, draw_buf;
  logic [29:0] frames;
  logic [15:0] palette [16];
  localparam int FB_AW = FB_DOUBLE ? 16 : 15;
  logic [3:0]  fb [2**FB_AW];
  logic [3:0]  fb_q;
  logic        fb_we;
  logic [15:0] fb_wa;
  logic [3:0]  fb_wd;
  always_ff @(posedge clk) begin
    if (fb_we) fb[fb_wa[FB_AW-1:0]] <= fb_wd;
    fb_q <= fb[FB_AW'({show, py, px})];
  end
  lcd_stream #(.CLK_HZ(LCD_HZ)) lcd (
      .clk, .rst, .x(px), .y(py), .pixel(palette[fb_q]), .frame,
      .lcd_rst(l_rst), .lcd_dc(l_dc), .lcd_copi(l_copi), .lcd_clk(l_clk), .lcd_cs(l_cs), .lcd_backlight(l_bl));

  // ------------------------------------------------------------------ the drawing engine
  // One pixel a clock: a rectangle (x0, y0, w, h) in a colour, or a character of the 8x8 font (a row fetched, then
  // its eight pixels).  The console's characters come from a FIFO filled by caml_ml_output_char.
  typedef enum logic [2:0] {E_IDLE, E_RECT, E_CH_ROW, E_CH_PIX} estate_t;
  estate_t     es;
  logic [7:0]  ex0, ex, ew, cx;     // rectangle origin x, current x, width; cursor x
  logic [6:0]  ey0, ey, eh, cy;
  logic [3:0]  ecol, colour;
  logic [4:0]  paper;
  logic [6:0]  ech;
  logic [2:0]  crow, ccol;
  wire  [7:0]  font_q;
  lcd_font font (.clk, .ch(ech), .row(crow), .q(font_q));

  // the console FIFO: 32 characters
  logic [7:0] cf [32];
  logic [5:0] cf_wp, cf_rp;
  wire        cf_empty = cf_wp == cf_rp;
  wire        cf_full = cf_wp[4:0] == cf_rp[4:0] && cf_wp[5] != cf_rp[5];
  logic       cf_overflow;
  always_ff @(posedge clk) if (putc_valid && !cf_full) cf[cf_wp[4:0]] <= putc_char;

  // Requests from the I/O space.  Everything that draws or changes how the engine draws (buffer, colour, paper,
  // cursor) waits until the engine is idle with the console empty and no request outstanding, so the program's
  // writes and its console characters take effect in the order it made them.
  logic        req_rect, req_char, req_cur;
  logic [7:0]  req_char_code, rq_x, rq_w;
  logic [6:0]  rq_y, rq_h;
  logic        ch_pending;      // a console character waiting for the newline before it
  wire         eng_takes = es == E_IDLE && !ch_pending && cf_empty;
  wire         engine_free = eng_takes && !req_rect && !req_char && !req_cur;

  // ------------------------------------------------------------------ the I/O space
  logic [14:0] ms_div;
  logic [29:0] ms;
  logic [7:0]  led_r;
  typedef enum logic [2:0] {IO_IDLE, IO_ENGINE, IO_CURSOR, IO_FP_WAIT, IO_CODE_A, IO_CODE_Q, IO_DONE} iostate_t;
  iostate_t    io;
  wire         io_new = trap_valid && io == IO_IDLE;
  wire [31:0]  a0 = trap_arg0[31:0], a1 = trap_arg1[31:0];
  wire         a0_code = CODE_RAM && a0 >= 32'h200000 && a0 < 32'h200000 + 4 * CODE_WORDS;
  logic [23:0] cw_hold;       // bytes 0..2 of the code word being written
  logic [1:0]  cb_lane;

  always_ff @(posedge clk) begin
    trap_ready <= 1'b0;
    fp_start   <= 1'b0;
    cb_we      <= 1'b0;
    pw_set     <= 1'b0;
    if (vm_rst) begin
      io <= IO_IDLE; led_r <= 8'd0; show_next <= 1'b0; draw_buf <= 1'b0; colour <= 4'd2; paper <= 5'd1;
      req_rect <= 1'b0; req_char <= 1'b0; req_cur <= 1'b0;
      rq_x <= 8'd0; rq_y <= 7'd0; rq_w <= 8'd0; rq_h <= 7'd0;
      for (int i = 0; i < 16; i++) palette[i] <= {i[3:0], 1'b0, i[3:0], 2'b0, i[3:0], 1'b0};  // greys
    end else begin
      if (eng_takes) begin req_rect <= 1'b0; req_char <= 1'b0; req_cur <= 1'b0; end  // the engine took it (below)
      case (io)
        IO_IDLE: if (trap_valid) begin
          case (trap_prim)
            TRAP_FP_A: begin fp_a <= {a1, a0}; trap_ready <= 1'b1; io <= IO_DONE; end
            TRAP_FP_B: begin fp_b <= {a1, a0}; trap_ready <= 1'b1; io <= IO_DONE; end
            TRAP_FP_HI: begin trap_result <= {4'b0, fp_res[63:32]}; trap_ready <= 1'b1; io <= IO_DONE; end
            TRAP_FP_EXEC: begin fp_op <= a0[3:0]; fp_start <= 1'b1; io <= IO_FP_WAIT; end
            TRAP_IO_READ: begin
              cb_addr <= CODE_AW'((a0 - 32'h200000) >> 2); cb_lane <= a0[1:0];
              case (a0)
                0: trap_result <= VW'(led_r);
                1: trap_result <= VW'(js);
                2: trap_result <= VW'(ms);
                3: trap_result <= VW'(frames);
                12: trap_result <= VW'(CLK_HZ);
                32'h100c: trap_result <= VW'(code_words);
                default: trap_result <= '0;
              endcase
              if (a0 == 10) io <= IO_CURSOR;   // where the console's queued text leaves it
              else if (a0_code) io <= IO_CODE_A;
              else begin trap_ready <= 1'b1; io <= IO_DONE; end
            end
            TRAP_IO_WRITE: begin
              if (a0 >= 4 && a0 <= 11 && a0 != 8) io <= IO_ENGINE;      // waits for the engine
              else if (a0_code) begin
                case (a0[1:0])
                  2'd0: cw_hold[7:0] <= a1[7:0];
                  2'd1: cw_hold[15:8] <= a1[7:0];
                  2'd2: cw_hold[23:16] <= a1[7:0];
                  default: begin
                    cb_addr <= CODE_AW'((a0 - 32'h200000) >> 2); cb_wd <= {a1[7:0], cw_hold}; cb_we <= 1'b1;
                  end
                endcase
                trap_ready <= 1'b1; io <= IO_DONE;
              end else begin
                if (a0 == 32'h100c) begin pw_set <= 1'b1; pw_val <= a1; end
                case (a0)
                  0: led_r <= a1[7:0];
                  3: show_next <= a1[0];
                  8: begin rq_x <= a1[7:0]; rq_y <= a1[14:8]; end
                  default: if (a0[31:4] == 1) palette[a0[3:0]] <= a1[15:0];
                endcase
                trap_ready <= 1'b1; io <= IO_DONE;
              end
            end
            default: begin trap_result <= '0; trap_ready <= 1'b1; io <= IO_DONE; end
          endcase
        end
        IO_ENGINE: if (engine_free) begin
          case (a0)
            4:  draw_buf <= a1[0];
            5:  colour <= a1[3:0];
            6:  paper <= a1[7:4] != 0 ? 5'd16 : a1[4:0];
            7:  begin rq_x <= a1[7:0]; rq_y <= a1[14:8]; rq_w <= 8'd1; rq_h <= 7'd1; req_rect <= 1'b1; end
            9:  begin rq_w <= a1[7:0]; rq_h <= a1[14:8]; req_rect <= 1'b1; end
            10: begin rq_x <= a1[7:0]; rq_y <= a1[14:8]; req_cur <= 1'b1; end
            default: begin req_char <= 1'b1; req_char_code <= a1[7:0]; end
          endcase
          trap_ready <= 1'b1; io <= IO_DONE;
        end
        IO_CODE_A: io <= IO_CODE_Q;            // the address went in at the trap; the word is out next cycle
        IO_CODE_Q: begin
          trap_result <= VW'(cb_q >> (8 * cb_lane) & 32'hFF); trap_ready <= 1'b1; io <= IO_DONE;
        end
        IO_CURSOR: if (engine_free) begin
          trap_result <= VW'({cy, cx}); trap_ready <= 1'b1; io <= IO_DONE;
        end
        IO_FP_WAIT: if (fp_done) begin
          fp_res <= fp_result;
          trap_result <= {4'b0, fp_is_cmp ? {31'd0, fp_flag} : fp_result[31:0]};
          trap_ready <= 1'b1; io <= IO_DONE;
        end
        IO_DONE: if (!trap_valid) io <= IO_IDLE;
        default: io <= IO_IDLE;
      endcase
    end
  end

  // the engine itself
  logic [7:0] ch_code;
  logic       ch_advance;      // a character drawn moves the cursor on
  always_ff @(posedge clk) begin
    fb_we <= 1'b0;
    if (vm_rst) begin
      es <= E_IDLE; cx <= 8'd0; cy <= 7'd0; cf_rp <= '0; ch_pending <= 1'b0;
    end else begin
      case (es)
        E_IDLE:
          if (ch_pending) begin
            ch_pending <= 1'b0; ech <= ch_code[6:0]; crow <= 3'd0; ch_advance <= 1'b1; es <= E_CH_ROW;
          end else if (!cf_empty) begin
            cf_rp <= cf_rp + 1'b1;
            case (cf[cf_rp[4:0]])
              8'h0a: begin  // newline: the next line, cleared unless there is no paper
                cx <= 8'd0;
                cy <= cy >= 7'd120 ? 7'd0 : cy + 7'd8;
                ex <= 8'd0; ey <= cy >= 7'd120 ? 7'd0 : cy + 7'd8; ex0 <= 8'd0; ey0 <= cy >= 7'd120 ? 7'd0 : cy + 7'd8;
                ew <= 8'd160; eh <= 7'd8; ecol <= paper[3:0];
                if (!paper[4]) es <= E_RECT;
              end
              8'h0d: cx <= 8'd0;
              8'h0c: begin cx <= 8'd0; cy <= 7'd0; ex <= 8'd0; ey <= 7'd0; ex0 <= 8'd0; ey0 <= 7'd0;
                           ew <= 8'd160; eh <= 7'd0; ecol <= paper[4] ? 4'd0 : paper[3:0]; es <= E_RECT; end
              default:
                if (cx > 8'd152) begin  // past the edge: a newline first, then this character
                  ch_pending <= 1'b1; ch_code <= cf[cf_rp[4:0]];
                  cx <= 8'd0; cy <= cy >= 7'd120 ? 7'd0 : cy + 7'd8;
                  ex <= 8'd0; ey <= cy >= 7'd120 ? 7'd0 : cy + 7'd8; ex0 <= 8'd0; ey0 <= cy >= 7'd120 ? 7'd0 : cy + 7'd8;
                  ew <= 8'd160; eh <= 7'd8; ecol <= paper[3:0];
                  if (!paper[4]) es <= E_RECT;
                end else begin
                  ech <= cf[cf_rp[4:0]][6:0]; crow <= 3'd0; ch_advance <= 1'b1; es <= E_CH_ROW;
                end
            endcase
          end else if (req_cur) begin
            cx <= rq_x; cy <= rq_y;
          end else if (req_rect) begin
            ex0 <= rq_x; ex <= rq_x; ey0 <= rq_y; ey <= rq_y; ew <= rq_w; eh <= rq_h; ecol <= colour;
            if (rq_w != 0 && rq_h != 0) es <= E_RECT;
          end else if (req_char) begin
            ech <= req_char_code[6:0]; crow <= 3'd0; ch_advance <= 1'b1; es <= E_CH_ROW;
          end
        E_RECT: begin
          // eh == 0 stands for the whole height (the clear of '\f')
          fb_we <= ex < 8'd160; fb_wa <= {draw_buf, ey, ex}; fb_wd <= ecol;
          if (ex == ex0 + ew - 1'b1 || ex == 8'd255) begin
            ex <= ex0;
            if (eh == 0 ? ey == 7'd127 : (ey == ey0 + eh - 1'b1 || ey == 7'd127)) es <= E_IDLE;
            else ey <= ey + 1'b1;
          end else ex <= ex + 1'b1;
        end
        E_CH_ROW: begin ccol <= 3'd0; es <= E_CH_PIX; end   // the font row is fetched this cycle
        E_CH_PIX: begin
          fb_we <= (font_q[ccol] || !paper[4]) && cx + ccol < 8'd160 && cy + crow < 8'd128;
          fb_wa <= {draw_buf, 7'(cy + crow), 8'(cx + ccol)};
          fb_wd <= font_q[ccol] ? colour : paper[3:0];
          ccol <= ccol + 1'b1;
          if (ccol == 3'd7) begin
            if (crow == 3'd7) begin
              es <= E_IDLE;
              if (ch_advance) cx <= cx + 8'd8;
            end else begin crow <= crow + 1'b1; es <= E_CH_ROW; end
          end
        end
        default: es <= E_IDLE;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (vm_rst) begin cf_wp <= '0; cf_overflow <= 1'b0; end
    else if (putc_valid) begin
      if (cf_full) cf_overflow <= 1'b1;
      else cf_wp <= cf_wp + 1'b1;
    end
  end

  // ------------------------------------------------------------------ time, frames, LEDs
  always_ff @(posedge clk) begin
    if (sys_rst) begin ms_div <= '0; ms <= '0; frames <= '0; show <= 1'b0; end
    else begin
      if (ms_div == 15'(CLK_HZ / 1000 - 1)) begin ms_div <= '0; ms <= ms + 1'b1; end
      else ms_div <= ms_div + 1'b1;
      if (frame) begin frames <= frames + 1'b1; show <= show_next; end
    end
  end
  // The program owns the LEDs; a fetch outside the program shows 0xA5 instead, and a lost console character
  // lights LED 7.
  assign led = oob_hit && !vm_rst ? 8'hA5 : {led_r[7] | cf_overflow, led_r[6:0]};

endmodule
`default_nettype wire
