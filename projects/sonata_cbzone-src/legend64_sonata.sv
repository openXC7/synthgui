// SPDX-License-Identifier: Apache-2.0
// legend64 on the lowRISC Sonata board (xc7a50t), bare metal: the core, block RAM for the program and its data, a
// double-buffered 4-bit framebuffer shown on the board's 160x128 LCD, the joystick, the LEDs and a timer.
// No external memory: everything is in the FPGA.  With SONATA_UART defined (the debug project, sonata_cbzone_debug),
// a UART on the board's ser0 too; the game itself has none.
//
//   0x0200_0000  CLINT: msip +0x0, mtimecmp +0x4000, mtime +0xbff8 (counts clock cycles)
//   0x1000_0000  16550-compatible UART, byte registers (SONATA_UART only; ser0, 115200 8N1)
//   0x2000_0000  board: +0x00 LEDs (write), {js, LEDs} (read: js bit 0 left, 1 up, 2 press, 3 down, 4 right in
//                bits 12:8); +0x08 the clock in Hz; +0x10 the buffer shown (bit 0, write; taken at the next frame),
//                and read: {frames sent, the buffer shown}; +0x100 + 8 * i palette entry i (RGB565), i = 0..15
//   0x3000_0000  framebuffer: buffer 0 at +0x0000, buffer 1 at +0x4000; 160 x 128 pixels of 4 bits, a row 80
//                bytes, the left pixel of each pair in the low nibble; reads and writes of any size
//   0x8000_0000  RAM: the program, its data and stack (RAM_HEX), 2^(RAM_AW+3) bytes; reset entry
module legend64_sonata #(
    parameter int unsigned CLK_HZ = 25_000_000,
    parameter              RAM_HEX = "cbzone.hex",
    parameter int          RAM_AW = 15,             // in 64-bit words: 15 is 256 KiB (cbzone needs ~180 KiB)
    parameter int unsigned LCD_HZ = CLK_HZ           // the clock lcd_stream times its start-up delays by (a simulation shortens them)
) (
    input  wire       mainClk,
    input  wire       nrst,
    input  wire [4:0] navSw,
    output wire [7:0] usrLed,
`ifdef SONATA_UART
    output wire       ser0_tx,
`endif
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

  logic core_rst_n = 1'b0;
  always_ff @(posedge clk) core_rst_n <= !rst;

  // ------------------------------------------------------------------ the core
  logic        imem_req, imem_gnt, imem_rvalid;
  logic [63:0] imem_addr;
  logic [31:0] imem_rdata;
  logic        dmem_req, dmem_we, dmem_gnt, dmem_rvalid;
  logic [63:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [7:0]  dmem_be;
  logic [63:0] mtime, mtimecmp;
  logic        msip;
  legend64 #(.RESET_PC(64'h0000_0000_8000_0000), .MMU(1'b0)) u_core (
      .clk, .rst_n(core_rst_n),
      .imem_req, .imem_addr, .imem_gnt, .imem_rvalid, .imem_rdata,
      .dmem_req, .dmem_we, .dmem_addr, .dmem_wdata, .dmem_be, .dmem_gnt, .dmem_rvalid, .dmem_rdata,
      .irq_m_ext(1'b0), .irq_m_timer(mtime >= mtimecmp), .irq_m_soft(msip), .irq_s_ext(1'b0), .time_i(mtime),
      .tr_valid(), .tr_pc(), .tr_insn(), .tr_wen(), .tr_fwen(), .tr_rd(), .tr_wdata(),
      .tr_trap(), .tr_trap_late(), .tr_cause(), .tr_epc(), .tr_tval()
  );

  logic i_ram, d_ram, d_fb, d_mmio;
  assign i_ram  = imem_addr[63:31] == 33'h1 && imem_addr[30:RAM_AW+3] == '0;
  assign d_ram  = dmem_addr[63:31] == 33'h1 && dmem_addr[30:RAM_AW+3] == '0;
  assign d_fb   = dmem_addr[63:15] == 49'h6000;               // 0x3000_0000 .. 0x3000_7fff
  assign d_mmio = !d_ram && !d_fb;

  // ------------------------------------------------------------------ RAM (as legend64_soc's boot memory)
  // A fetch is accepted at once and occupies the next cycle (bi_v), during which the instruction port accepts
  // nothing, so its answer cannot meet a later fetch's.
  logic [63:0]       ram_iq, ram_dq;
  logic              ram_i_rv, ram_i_hi, ram_d_rv, none_i_rv, bi_v, bi_hi, i_req;
  logic [RAM_AW-1:0] bi_addr;
  assign i_req = imem_req && !bi_v;
  always_ff @(posedge clk) begin
    bi_v    <= i_req && i_ram && core_rst_n;
    bi_hi   <= imem_addr[2];
    bi_addr <= imem_addr[RAM_AW+2:3];
  end
  legend_tdp_be #(.AW(RAM_AW), .NB(8), .INIT_FILE(RAM_HEX)) u_ram (
      .clk,
      .a_addr(bi_addr), .a_q(ram_iq),
      .b_addr(dmem_addr[RAM_AW+2:3]), .b_we((dmem_req && dmem_we && d_ram) ? dmem_be : 8'h00),
      .b_d(dmem_wdata), .b_q(ram_dq)
  );

  // ------------------------------------------------------------------ framebuffer and LCD
  wire [7:0]  px;
  wire [6:0]  py;
  wire        frame;
  logic       show, show_next;
  logic [31:0] frames;
  logic [63:0] fb_lq, fb_dq;
  logic [15:0] palette [16];
  wire [14:0] pix_i = {py, 7'b0} + {2'b0, py, 5'b0} + {7'b0, px};  // y * 160 + x
  legend_tdp_be #(.AW(12), .NB(8)) u_fb (
      .clk,
      .a_addr({show, pix_i[14:4]}), .a_q(fb_lq),
      .b_addr(dmem_addr[14:3]), .b_we((dmem_req && dmem_we && d_fb) ? dmem_be : 8'h00),
      .b_d(dmem_wdata), .b_q(fb_dq)
  );
  logic [3:0] nib_i;
  always_ff @(posedge clk) nib_i <= pix_i[3:0];
  wire [3:0] colour = fb_lq[{nib_i, 2'b00} +: 4];
  lcd_stream #(.CLK_HZ(LCD_HZ)) lcd (
      .clk, .rst, .x(px), .y(py), .pixel(palette[colour]), .frame,
      .lcd_rst(l_rst), .lcd_dc(l_dc), .lcd_copi(l_copi), .lcd_clk(l_clk), .lcd_cs(l_cs), .lcd_backlight(l_bl));

  // ------------------------------------------------------------------ peripherals
  logic        mmio_acc, mmio_wr, mmio_rd, mmio_rv, fb_rv;
  logic [7:0]  uart_q;
  logic [31:0] wr32;
  logic [63:0] mmio_q;
  assign mmio_acc = dmem_req && dmem_gnt && d_mmio;
  assign mmio_wr  = mmio_acc && dmem_we;
  assign mmio_rd  = mmio_acc && !dmem_we;
  assign wr32     = dmem_addr[2] ? dmem_wdata[63:32] : dmem_wdata[31:0];
`ifdef SONATA_UART
  wire uart_tx;
  OBUF ob_tx (.I(uart_tx), .O(ser0_tx));
  legend_uart16550 #(.CLK_HZ(CLK_HZ)) u_uart (
      .clk, .rst(!core_rst_n),
      .sel(mmio_acc && dmem_addr[31:3] == 29'h1000_0000 >> 3), .we(dmem_we), .addr(dmem_addr[2:0]),
      .wdata(dmem_wdata[{dmem_addr[2:0], 3'b000}+:8]), .rdata(uart_q), .irq(),
      .rx(1'b1), .tx(uart_tx)
  );
`else
  assign uart_q = 8'h0;
`endif

  always_ff @(posedge clk) begin
    mtime <= mtime + 64'd1;
    if (frame) begin
      show   <= show_next;
      frames <= frames + 32'd1;
    end
    if (!core_rst_n) begin
      led <= '0; msip <= 1'b0; mtime <= '0; mtimecmp <= '1; mmio_rv <= 1'b0; mmio_q <= '0;
      show <= 1'b0; show_next <= 1'b0; frames <= '0;
      for (int i = 0; i < 16; i++) palette[i] <= {i[3:0], 1'b0, i[3:0], 2'b0, i[3:0], 1'b0};  // greys
    end else begin
      mmio_rv <= mmio_rd;
      if (mmio_wr) begin
        case (dmem_addr[31:0])
          32'h0200_0000: msip <= wr32[0];
          32'h0200_4000: mtimecmp <= dmem_wdata;
          32'h0200_bff8: mtime <= dmem_wdata;
          32'h2000_0000: led <= wr32[7:0];
          32'h2000_0010: show_next <= wr32[0];
          default: if (dmem_addr[31:7] == 25'h40_0002) palette[dmem_addr[6:3]] <= wr32[15:0];  // 0x2000_0100
        endcase
      end
      if (mmio_rd) begin
        case ({dmem_addr[31:3], 3'b000})
          32'h0200_0000: mmio_q <= {63'b0, msip};
          32'h0200_4000: mmio_q <= mtimecmp;
          32'h0200_bff8: mmio_q <= mtime;
          32'h1000_0000: mmio_q <= {8{uart_q}};
          32'h2000_0000: mmio_q <= {51'b0, js, led};
          32'h2000_0008: mmio_q <= {32'b0, CLK_HZ};
          32'h2000_0010: mmio_q <= {31'b0, frames, show};
          default:       mmio_q <= '0;
        endcase
      end
    end
  end

  // ------------------------------------------------------------------ bus responses
  assign imem_gnt = !bi_v;
  always_ff @(posedge clk) begin
    ram_i_rv  <= bi_v;
    none_i_rv <= i_req && imem_gnt && !i_ram;
    ram_i_hi  <= bi_hi;
    ram_d_rv  <= dmem_req && !dmem_we && d_ram;
    fb_rv     <= dmem_req && !dmem_we && d_fb;
    if (!core_rst_n) begin ram_i_rv <= 1'b0; none_i_rv <= 1'b0; ram_d_rv <= 1'b0; ram_i_hi <= 1'b0; fb_rv <= 1'b0; end
  end
  assign imem_rvalid = ram_i_rv || none_i_rv;
  assign imem_rdata  = ram_i_rv ? (ram_i_hi ? ram_iq[63:32] : ram_iq[31:0]) : 32'h0;
  assign dmem_gnt    = 1'b1;
  assign dmem_rvalid = ram_d_rv || fb_rv || mmio_rv;
  assign dmem_rdata  = ram_d_rv ? ram_dq : fb_rv ? fb_dq : mmio_q;
endmodule
