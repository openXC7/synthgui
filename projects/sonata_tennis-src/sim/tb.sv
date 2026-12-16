// Simulation of tennis (verilator --binary, see run.sh).  There is no frame buffer to look at, so the testbench keeps
// the colour the logic gives for each position the LCD is at: a screenshot is what the LCD is being sent.  The
// joystick follows NAV_SCRIPT, a command a line: "CYCLE nav HEX" (navSw, active low: 1f nothing, 1b press, 0f up,
// 1e down) or "CYCLE shot N" (shotN.ppm).  LEDs are reported as they change.
module tb;
  logic clk = 0, nrst = 0;
  logic [4:0] nav = 5'h1f;
  wire [7:0] led;
  wire a, b, c, d, e, f;
  always #20 clk = ~clk;
  tennis #(.LCD_HZ(25_000)) dut (.mainClk(clk), .nrst, .navSw(nav), .usrLed(led),
      .lcd_rst(a), .lcd_dc(b), .lcd_copi(c), .lcd_clk(d), .lcd_cs(e), .lcd_backlight(f));
  longint now = 0;
  always @(posedge clk) now <= now + 1;

  logic [15:0] img [128][160];
  always @(posedge clk) if (dut.x < 160) img[dut.y][dut.x] <= dut.pixel;

  task automatic shot(input string name);
    integer fd, x, y;
    logic [15:0] p;
    fd = $fopen(name, "wb");
    $fwrite(fd, "P6\n160 128\n255\n");
    for (y = 0; y < 128; y++) for (x = 0; x < 160; x++) begin
      p = img[y][x];
      $fwrite(fd, "%c%c%c", {p[15:11], p[15:13]}, {p[10:5], p[10:9]}, {p[4:0], p[4:2]});
    end
    $fclose(fd);
  endtask

  logic [7:0] led_was = 0;
  always @(posedge clk) begin
    if (led != led_was) $display("[%0d] LEDs %02h  mode %0d score %0d-%0d", now, led, dut.mode, dut.lscore, dut.rscore);
    led_was <= led;
  end
  // each frame the mode or the ball's direction changes: where the ball and the bats are
  logic [1:0] mode_was = 0;
  logic vx_neg_was = 0;
  always @(posedge clk) if (dut.frame) begin
    if (dut.mode != mode_was || (dut.vx < 0) != vx_neg_was)
      $display("[%0d] mode %0d attract %0d ball %0d,%0d v %0d,%0d bats %0d %0d score %0d-%0d", now, dut.mode, dut.attract,
               dut.bx >>> 4, dut.by >> 4, dut.vx, dut.vy, dut.ly, dut.ry, dut.lscore, dut.rscore);
    mode_was <= dut.mode;
    vx_neg_was <= dut.vx < 0;
    $fflush();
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
          $display("[%0d] shot %0d: mode %0d score %0d-%0d, your bat at row %0d", now, val, dut.mode, dut.lscore, dut.rscore, dut.ly);
        end
      end
    end
  end
`endif
  initial begin
    repeat (10) @(posedge clk);
    nrst = 1;
    repeat (`CYCLES) @(posedge clk);
    $display("[%0d] end: mode %0d score %0d-%0d", now, dut.mode, dut.lscore, dut.rscore);
    shot("end.ppm");
    $finish;
  end
endmodule
