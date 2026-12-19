// Simulation of ocaml_sonata (verilator --binary, see run.sh).  The joystick follows a script, NAV_SCRIPT, a
// command a line: "CYCLE nav HEX" sets navSw (active low; sonata_board.v turns the stick a quarter: 1f nothing,
// 1b press, 0f up, 1e down, 1d left, 17 right) and "CYCLE shot N" writes the buffer being shown as shotN.ppm.
// The program's console output (caml_ml_output_char) is echoed here.  The run ends after CYCLES clocks, or when
// the processor halts.
module tb;
  logic clk = 0, nrst = 0;
  logic [4:0] nav = 5'h1f;
  wire [7:0] led;
  wire a, b, c, d, e, f;
  always #20 clk = ~clk;
  ocaml_sonata #(.CODE_HEX(`CODE_HEX), .DATA_HEX(`DATA_HEX), .LCD_HZ(25_000)
`ifdef DUT_PARAMS
      , `DUT_PARAMS
`endif
  ) dut (
      .mainClk(clk), .nrst, .navSw(nav), .usrLed(led),
      .lcd_rst(a), .lcd_dc(b), .lcd_copi(c), .lcd_clk(d), .lcd_cs(e), .lcd_backlight(f));
  longint now = 0;
  always @(posedge clk) now <= now + 1;

  task automatic shot(input string name);
    integer fd, x, y;
    logic [15:0] p, idx;
    fd = $fopen(name, "wb");
    $fwrite(fd, "P6\n160 128\n255\n");
    for (y = 0; y < 128; y++) for (x = 0; x < 160; x++) begin
      idx = dut.FB_DOUBLE ? {dut.show, y[6:0], x[7:0]} : {1'b0, y[6:0], x[7:0]};
      p = dut.palette[dut.fb[idx]];
      $fwrite(fd, "%c%c%c", {p[15:11], p[15:13]}, {p[10:5], p[10:9]}, {p[4:0], p[4:2]});
    end
    $fclose(fd);
  endtask

  always @(posedge clk) if (dut.putc_valid) $write("%c", dut.putc_char);
  // TEXT_ECHO: characters drawn with I/O 11 above row 72 (a program's own terminal), a line break where one starts
  // at the left edge
`ifdef TEXT_ECHO
  always @(posedge clk)
    if (dut.io == 3'd1 && dut.engine_free && dut.a0 == 11 && dut.cy < 72) begin
      if (dut.cx == 0) $write("\n");
      $write("%c", dut.a1[7:0]);
    end
`endif
  logic [7:0] led_was = 0;
  always @(posedge clk) begin
    if (led != led_was && `SHOW_LEDS) $display("[%0d] LEDs %02h", now, led);
    led_was <= led;
    if (dut.halted) begin $display("halted at %0d, accu %h", now, dut.accu); shot("halt.ppm"); $finish; end
  end

`ifdef NAV_SCRIPT
  integer sf, sc, at, val;
  reg [8*8-1:0] cmd;
  initial begin
    sf = $fopen(`NAV_SCRIPT, "r");
    while (sf != 0 && !$feof(sf)) begin
      sc = $fscanf(sf, "%d %s %h\n", at, cmd, val);
      if (sc == 3) begin
        while (now < at) @(posedge clk);
        if (cmd == "nav") nav = val[4:0];
        else if (cmd == "shot") begin
          shot($sformatf("shot%0d.ppm", val));
          $display("\n[%0d] shot %0d: buffer %0d, LEDs %02h", now, val, dut.show, led);
        end
      end
    end
  end
`endif
  initial begin
    repeat (10) @(posedge clk);
    nrst = 1;
    repeat (`CYCLES) @(posedge clk);
    $display("\n[%0d] end: frames %0d, LEDs %02h, pc %0d", now, dut.frames, led, dut.pc);
    shot("end.ppm");
    $finish;
  end
endmodule
