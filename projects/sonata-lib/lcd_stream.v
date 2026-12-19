// Debug console for the Sonata board's 160x128 ST7735 LCD.
// Full-screen pixel stream for the Sonata board's 160x128 ST7735 LCD.
//
// The panel is initialised as lcd_dbg does (lcd_init_rom), then the whole screen is sent again and again, ~30 frames a
// second from 25 MHz: there is no frame buffer.  For each pixel the module puts its position on (x, y) and samples
// `pixel` (RGB565) three clocks later, so the caller may take two registered steps to work the colour out (a ROM read,
// say).  `frame` pulses for one clock as the last pixel of a frame goes out: the moment to move a game on.
//
// SPI mode 0 at clk/2 (12.5 MHz from 25 MHz).  SWAP_RB: the panel runs in BGR order, so red and blue are swapped
// here; the caller writes plain RGB565.
module lcd_stream #(
    parameter CLK_HZ = 25_000_000,
    parameter SWAP_RB = 1
) (
    input wire clk,
    input wire rst,
    output reg [7:0] x,
    output reg [6:0] y,
    input wire [15:0] pixel,
    output reg frame,
    output reg lcd_rst,
    output wire lcd_dc,
    output wire lcd_copi,
    output reg lcd_clk,
    output reg lcd_cs,
    output wire lcd_backlight
);
    localparam [10:0] FH_BASE = 9'd256;

    // ---- SPI byte engine (as lcd_dbg)
    reg req_t = 1'b0, ack_t = 1'b0, busy = 1'b0, ph = 1'b0, dcr = 1'b0, keepr = 1'b0;
    reg [7:0] sh = 8'h00;
    reg [3:0] bc = 4'h0;
    reg [7:0] tx_byte = 8'h00;
    reg tx_dc = 1'b0, tx_keep = 1'b0;
    wire idle = (req_t == ack_t) && !busy;

    assign lcd_copi = sh[7];
    assign lcd_dc = dcr;

    always @(posedge clk) begin
        if (rst) begin
            ack_t <= req_t;
            busy <= 1'b0;
            ph <= 1'b0;
            lcd_clk <= 1'b0;
            lcd_cs <= 1'b1;
        end else if (!busy) begin
            if (req_t != ack_t) begin
                ack_t <= req_t;
                sh <= tx_byte;
                dcr <= tx_dc;
                keepr <= tx_keep;
                busy <= 1'b1;
                lcd_cs <= 1'b0;
                bc <= 4'h0;
                ph <= 1'b0;
            end
        end else if (!ph) begin
            lcd_clk <= 1'b1;
            ph <= 1'b1;
        end else begin
            lcd_clk <= 1'b0;
            ph <= 1'b0;
            sh <= {sh[6:0], 1'b0};
            bc <= bc + 4'h1;
            if (bc == 4'h7) begin
                busy <= 1'b0;
                if (!keepr) lcd_cs <= 1'b1;
            end
        end
    end

    reg [8:0] rom_a = 9'd0;
    wire [10:0] rom_q;
    lcd_init_rom rom (.clk(clk), .a(rom_a), .q(rom_q));

    // ---- sequencer
    localparam S_ROM = 4'd0, S_ROMQ = 4'd1, S_DELAY = 4'd3,
               S_P0 = 4'd4, S_P1 = 4'd5, S_P2 = 4'd6, S_HI = 4'd7, S_LO = 4'd8;
    reg [3:0] st = S_ROM;
    reg hdr = 1'b0;
    reg [7:0] ms_left = 8'h00;
    reg [$clog2(CLK_HZ / 1000):0] tick = 0;
    reg [15:0] pix = 16'h0;

    wire [2:0] etype = rom_q[10:8];
    wire last_px = (x == 8'd159) && (y == 7'd127);

    assign lcd_backlight = hdr;

    always @(posedge clk) begin
        frame <= 1'b0;
        if (rst) begin
            st <= S_ROM;
            rom_a <= 9'd0;
            hdr <= 1'b0;
            lcd_rst <= 1'b1;
            x <= 8'd0;
            y <= 7'd0;
        end else case (st)
            S_ROM: st <= S_ROMQ;
            S_ROMQ: case (etype)
                3'd0, 3'd1, 3'd4: if (idle) begin
                    tx_byte <= rom_q[7:0];
                    tx_dc <= (etype == 3'd1);
                    tx_keep <= (etype == 3'd4);
                    req_t <= ~req_t;
                    rom_a <= rom_a + 9'd1;
                    st <= S_ROM;
                end
                3'd2: begin
                    ms_left <= rom_q[7:0];
                    tick <= 0;
                    rom_a <= rom_a + 9'd1;
                    st <= S_DELAY;
                end
                3'd5, 3'd6: begin
                    lcd_rst <= (etype == 3'd6);
                    rom_a <= rom_a + 9'd1;
                    st <= S_ROM;
                end
                default: begin  // end of list: init, then each frame's header, then the pixels
                    if (!hdr) begin
                        hdr <= 1'b1;
                        rom_a <= FH_BASE[8:0];
                        st <= S_ROM;
                    end else if (idle) begin
                        rom_a <= FH_BASE[8:0];
                        x <= 8'd0;
                        y <= 7'd0;
                        st <= S_P0;
                    end
                end
            endcase
            S_DELAY:
                if (ms_left == 8'd0) st <= S_ROM;
                else if (tick == CLK_HZ / 1000 - 1) begin
                    tick <= 0;
                    ms_left <= ms_left - 8'd1;
                end else tick <= tick + 1;
            S_P0: st <= S_P1;  // the caller's two steps
            S_P1: st <= S_P2;
            S_P2: begin
                pix <= SWAP_RB ? {pixel[4:0], pixel[10:5], pixel[15:11]} : pixel;
                st <= S_HI;
            end
            S_HI: if (idle) begin
                tx_byte <= pix[15:8];
                tx_dc <= 1'b1;
                tx_keep <= 1'b1;
                req_t <= ~req_t;
                st <= S_LO;
            end
            S_LO: if (idle) begin
                tx_byte <= pix[7:0];
                tx_dc <= 1'b1;
                tx_keep <= !last_px;
                req_t <= ~req_t;
                if (last_px) begin
                    frame <= 1'b1;
                    st <= S_ROM;
                end else begin
                    if (x == 8'd159) begin
                        x <= 8'd0;
                        y <= y + 7'd1;
                    end else x <= x + 8'd1;
                    st <= S_P0;
                end
            end
            default: st <= S_ROM;
        endcase
    end
endmodule
