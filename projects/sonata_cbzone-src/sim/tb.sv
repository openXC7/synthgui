// Simulation of legend64_sonata: runs CYCLES clocks, then reports the LEDs and the buffer shown and writes the
// framebuffer (fb.hex) and the palette (palette.hex); view.sh makes a picture of them.  verilator --binary, see sim/run.sh.
module tb;
  logic clk = 0, nrst = 0;
  logic [4:0] nav = 5'h1f;
  wire [7:0] led;
  wire a, b, c, d, e, f;
  always #20 clk = ~clk;
  legend64_sonata #(.RAM_HEX(`RAM_HEX), .LCD_HZ(25_000)) dut (.mainClk(clk), .nrst, .navSw(nav), .usrLed(led),
      .lcd_rst(a), .lcd_dc(b), .lcd_copi(c), .lcd_clk(d), .lcd_cs(e), .lcd_backlight(f));
  integer fd, x;
  integer ntr = 0;
  always @(posedge clk) begin
    if (dut.u_core.tr_valid && ntr < `TRACE) begin ntr++; $display("retire %h %h", dut.u_core.tr_pc, dut.u_core.tr_insn); end
    if (dut.u_core.tr_trap) $display("TRAP cause %h epc %h tval %h", dut.u_core.tr_cause, dut.u_core.tr_epc, dut.u_core.tr_tval);
  end
`ifdef SONATA_UART
  // what the program writes to the UART's transmit register, on the console
  always @(posedge clk) if (dut.u_uart.sel && dut.u_uart.we && dut.u_uart.addr == 3'd0) $write("%c", dut.u_uart.wdata);
`endif
`ifdef DONE_LEDS
  // a test program says it has finished with this pattern on the LEDs (chess_test: 5a)
  always @(posedge clk) if (led == `DONE_LEDS) begin
    $display("done at %0d cycles", $time / 40);
    $finish;
  end
`endif
`ifdef PROFILE
  // every PROFILE cycles, the program counter of the instruction retiring then (or next): a profile, by function with
  // the program's symbols (riscv64-elf-nm)
  longint pcount = 0;
  logic psample = 0;
  always @(posedge clk) begin
    pcount <= pcount + 1;
    if (pcount % `PROFILE == 0) psample <= 1;
    if (psample && dut.u_core.tr_valid) begin $display("pc %h", dut.u_core.tr_pc); psample <= 0; end
  end
`endif
`ifdef FRAMESTATS
  // each frame the LCD starts: the lit pixels of the buffer it is about to send
  integer lit, w, n;
  always @(posedge clk) if (dut.frame) begin
    lit = 0;
    for (w = 0; w < 1280; w++) for (n = 0; n < 16; n++) if (dut.u_fb.mem[{dut.show_next, w[10:0]}][n*4 +: 4] != 0) lit++;
    $display("frame %0d buffer %0d lit %0d", dut.frames, dut.show_next, lit);
  end
`endif
`ifdef NAV_SCRIPT
  // the joystick from a script, a command a line: "CYCLE nav HEX" sets navSw (active low: 1f is nothing pressed;
  // sonata_board.v turns the stick a quarter: 1b the press, 0f up, 1e down, 1d left, 17 right), "CYCLE shot N" writes the framebuffer to shotN.hex
  integer sf, sc, at, val;
  reg [8*8-1:0] cmd;
  longint now = 0;
  always @(posedge clk) now <= now + 1;
  initial begin
    sf = $fopen(`NAV_SCRIPT, "r");
    while (sf != 0 && !$feof(sf)) begin
      sc = $fscanf(sf, "%d %s %h\n", at, cmd, val);
      if (sc == 3) begin
        while (now < at) @(posedge clk);
        if (cmd == "nav") nav = val[4:0];
        else if (cmd == "shot") begin
          $writememh($sformatf("shot%0d.hex", val), dut.u_fb.mem);
          $display("shot %0d at %0d: buffer %0d", val, at, dut.show);
        end
      end
    end
  end
`endif
  initial begin
    repeat (10) @(posedge clk);
    nrst = 1;
`ifdef PRESS_AT
    // the joystick pressed (navSw[2], active low) for a while, from PRESS_AT cycles: past the intro
    repeat (`PRESS_AT) @(posedge clk);
    nav[2] = 0;
    repeat (2_000_000) @(posedge clk);
    nav[2] = 1;
    repeat (`CYCLES - `PRESS_AT - 2_000_000) @(posedge clk);
`else
    repeat (`CYCLES) @(posedge clk);
`endif
    $display("frames %0d; LEDs %0d (0x%02h), showing buffer %0d (asked %0d)", dut.frames, led, led, dut.show, dut.show_next);
    $writememh("fb.hex", dut.u_fb.mem);
    fd = $fopen("palette.hex", "w");
    for (x = 0; x < 16; x++) $fwrite(fd, "%h\n", dut.palette[x]);
    $fclose(fd);
    $finish;
  end
endmodule
