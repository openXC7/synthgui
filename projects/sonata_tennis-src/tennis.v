// Sonata Tennis: a ball-and-bat tennis game made the way the first TV games were: no processor and no frame buffer.
// Every pixel's colour is worked out by logic at the moment the LCD asks for it (lcd_stream gives the position and
// takes the colour two clocks later), by comparing the position with where the bats, the ball, the net and the score
// digits are.  The game itself moves on once a frame, between frames.
//
// You are the left bat: the joystick up and down, faster the longer it is held.  The right bat is the machine: it follows the ball only once the ball
// is coming its way and past a point, no faster than a top speed, and aims with an error that changes at every return,
// so steep shots and the edges of its bat beat it.  The ball leaves a bat at an angle set by where it hit, and speeds
// up through a rally.  The ball is served from the bat of whoever won the last point.  First to 11 wins.  Until a game
// starts the machine plays both sides: a push of the stick starts one, and after a game a press starts the next.
// The LEDs show the score (you in the high four bits), and all light for a moment at each point.
module tennis (
    input wire mainClk,
    input wire nrst,
    input wire [4:0] navSw,
    output wire [7:0] usrLed,
    output wire lcd_rst, lcd_dc, lcd_copi, lcd_clk, lcd_cs, lcd_backlight
);
    parameter LCD_HZ = 25_000_000;   // the clock lcd_stream times its start-up delays by (a simulation shortens them)
    localparam UP = 1, PRESS = 2, DOWN = 3;   // joystick contacts (sonata_board)

    wire clk, rst;
    wire [4:0] js;
    reg [7:0] leds = 8'd0;
    wire l_rst, l_dc, l_copi, l_clk, l_cs, l_bl;
    sonata_board board (
        .mainClk(mainClk), .nrst(nrst), .navSw(navSw), .usrLed(usrLed), .clk(clk), .rst(rst), .js(js), .led(leds),
        .l_rst(l_rst), .l_dc(l_dc), .l_copi(l_copi), .l_clk(l_clk), .l_cs(l_cs), .l_bl(l_bl),
        .lcd_rst(lcd_rst), .lcd_dc(lcd_dc), .lcd_copi(lcd_copi), .lcd_clk(lcd_clk), .lcd_cs(lcd_cs),
        .lcd_backlight(lcd_backlight));

    // ---- the court, in pixels
    localparam TOP = 26, BOT = 125;           // the ball's rows: lines above (24, 25) and below (126, 127)
    localparam BAT_H = 18, BALL = 3;
    localparam [6:0] BAT_MID = BAT_H / 2 - 1;   // the row of a bat a serve leaves from
    localparam LBAT_X = 6, RBAT_X = 151;      // bats are 3 wide
    localparam LFACE = LBAT_X + 3;            // the leftmost column the ball may be in at the left bat
    localparam RFACE = RBAT_X - BALL;         // the rightmost, at the right bat
    localparam BAT_MIN = TOP, BAT_MAX = BOT + 1 - BAT_H;
    localparam [7:0] WIN = 8'd11;
    localparam AI_SPEED = 2, AI_REACT = 60;   // pixels a frame; the column past which it moves towards the ball
    localparam signed [7:0] VX0 = 8'sd40, VXMAX = 8'sd84;   // 1/16 pixel a frame: 2.5 to 5.25 pixels

    // ---- state
    localparam [1:0] G_ATTRACT = 2'd0, G_SERVE = 2'd1, G_PLAY = 2'd2, G_OVER = 2'd3;
    reg [1:0] mode = G_ATTRACT;
    reg attract = 1'b1;                       // the machine plays both bats
    reg signed [12:0] bx = 13'sd1264;         // the ball's top left corner, in 1/16 pixel (bx may leave the screen)
    reg [10:0] by = 11'd1200;
    reg signed [7:0] vx = 8'sd40, vy = 8'sd16;
    reg [6:0] ly = 7'd60, ry = 7'd60;         // the bats' top rows
    reg [7:0] lscore = 8'd0, rscore = 8'd0;
    reg [5:0] wait_n = 6'd40;                 // frames before a serve
    reg [4:0] flash = 5'd0;
    reg signed [4:0] aim_err = 5'sd0;         // the machine's error for this shot, in pixels
    reg [7:0] frames = 8'd0;
    reg press_was = 1'b0;
    reg [3:0] held = 4'd0;                    // frames the stick has been held up or down, up to 15
    reg [15:0] lfsr = 16'hACE1;
    always @(posedge clk) lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};

    wire [7:0] x;
    wire [6:0] y;
    wire frame;
    reg [15:0] pixel = 16'd0;
    lcd_stream #(.CLK_HZ(LCD_HZ)) lcd (
        .clk(clk), .rst(rst), .x(x), .y(y), .pixel(pixel), .frame(frame),
        .lcd_rst(l_rst), .lcd_dc(l_dc), .lcd_copi(l_copi), .lcd_clk(l_clk), .lcd_cs(l_cs), .lcd_backlight(l_bl));

    // a bat moves towards a target row by at most `step` a frame, and stays on the court
    function [6:0] chase(input [6:0] at, input signed [8:0] want, input [2:0] step);
        reg signed [8:0] t;
        begin
            t = want < BAT_MIN ? BAT_MIN : want > BAT_MAX ? BAT_MAX : want;
            if (t > $signed({2'b0, at}) + step) chase = at + step;
            else if (t < $signed({2'b0, at}) - step) chase = at - step;
            else chase = t[6:0];
        end
    endfunction

    // the ball's new vy from where it met the bat: -11 (top) .. +11 (bottom) pixels from the bat's middle, 4/16 a pixel
    function signed [7:0] angle(input [6:0] ball_y, input [6:0] bat_y);
        reg signed [8:0] d;
        begin
            d = $signed({2'b0, ball_y}) + 1 - $signed({2'b0, bat_y}) - BAT_H / 2;
            angle = d * 4;
        end
    endfunction

    // ---- the game, once a frame
    reg signed [12:0] nbx;
    reg signed [11:0] nby;
    reg signed [8:0] bxi, nbxi;
    reg [6:0] byi, nbyi;
    reg signed [7:0] avx;
    reg [3:0] step;
    always @(posedge clk) begin
        if (rst) begin
            mode <= G_ATTRACT; attract <= 1'b1; lscore <= 8'd0; rscore <= 8'd0; wait_n <= 6'd40; flash <= 5'd0;
        end else if (frame) begin
            frames <= frames + 8'd1;
            press_was <= js[PRESS];
            held <= js[UP] == js[DOWN] ? 4'd0 : held == 4'd15 ? held : held + 4'd1;
            if (flash != 0) flash <= flash - 5'd1;
            leds <= flash != 0 ? 8'hFF : {lscore[3:0], rscore[3:0]};

            // a press starts a game, from the machine's own play or after one
            if ((js[PRESS] && !press_was && (mode == G_OVER || attract)) || (attract && js[UP] != js[DOWN])) begin
                attract <= 1'b0; lscore <= 8'd0; rscore <= 8'd0; mode <= G_SERVE; wait_n <= 6'd30; vx <= VX0;
            end else begin
                // the bats: yours from the stick, the machine's after the ball
                bxi = bx >>> 4;
                if (attract) begin
                    if (vx < 0 && bxi < 160 - AI_REACT) ly <= chase(ly, $signed({2'b0, by[10:4]}) + 1 - BAT_H / 2 - aim_err, AI_SPEED);
                    else ly <= chase(ly, 9'sd67, 1);
                end else if (js[UP] != js[DOWN]) begin
                    // yours speeds up gently while the stick is held: 2 pixels a frame for the first four frames, for
                    // placing it; 4 up to the tenth (a third of a second); then 6, for crossing the court
                    step = held < 4 ? 2 : held < 10 ? 4 : 6;
                    if (js[UP]) ly <= ly > BAT_MIN + step ? ly - step : BAT_MIN;
                    else ly <= ly < BAT_MAX - step ? ly + step : BAT_MAX;
                end
                if (mode == G_PLAY && vx > 0 && bxi > AI_REACT)
                    ry <= chase(ry, $signed({2'b0, by[10:4]}) + 1 - BAT_H / 2 + aim_err, AI_SPEED);
                else ry <= chase(ry, 9'sd67, 1);

                case (mode)
                    G_ATTRACT, G_SERVE, G_OVER:
                        if (mode == G_OVER) begin
                            if (attract) mode <= G_SERVE;
                        end else if (wait_n != 0) wait_n <= wait_n - 6'd1;
                        else begin
                            // served by the other side, from in front of its bat, towards whoever lost the last point
                            // (vx's sign is kept for that), so the ball crosses the whole court
                            mode <= G_PLAY;
                            if (vx < 0) begin
                                bx <= RFACE * 16;
                                by <= {ry + BAT_MID, 4'd0};
                            end else begin
                                bx <= LFACE * 16;
                                by <= {ly + BAT_MID, 4'd0};
                            end
                            vx <= vx < 0 ? -VX0 : VX0;
                            vy <= {{3{lfsr[7]}}, lfsr[7:3]};                         // -16..15
                            aim_err <= 5'sd0;
                        end
                    default: begin   // G_PLAY
                        nbx = bx + vx;
                        nby = $signed({1'b0, by}) + vy;
                        // the lines above and below send it back
                        if (nby < TOP * 16) begin nby = TOP * 32 - nby; vy <= -vy; end
                        else if (nby > (BOT + 1 - BALL) * 16) begin nby = (BOT + 1 - BALL) * 32 - nby; vy <= -vy; end
                        nbxi = nbx >>> 4;
                        nbyi = nby[10:4];
                        avx = (vx < 0 ? -vx : vx) + 8'sd3;
                        if (avx > VXMAX) avx = VXMAX;
                        if (vx < 0 && bxi >= LFACE && nbxi < LFACE &&
                            nbyi + BALL > ly && nbyi < ly + BAT_H) begin
                            // returned by the left bat: the machine picks its error for this shot
                            nbx = LFACE * 16;
                            vx <= avx;
                            vy <= angle(nbyi, ly);
                            aim_err <= $signed(lfsr[4:0]) > 5'sd9 ? 5'sd9 : $signed(lfsr[4:0]) < -5'sd9 ? -5'sd9 : $signed(lfsr[4:0]);
                        end else if (vx > 0 && bxi <= RFACE && nbxi > RFACE &&
                                     nbyi + BALL > ry && nbyi < ry + BAT_H) begin
                            nbx = RFACE * 16;
                            vx <= -avx;
                            vy <= angle(nbyi, ry);
                            aim_err <= $signed(lfsr[9:5]) > 5'sd7 ? 5'sd7 : $signed(lfsr[9:5]) < -5'sd7 ? -5'sd7 : $signed(lfsr[9:5]);
                        end else if (nbxi < -4 || nbxi > 162) begin
                            // a point: the ball is served next towards the one who lost it
                            if (nbxi < 0) begin
                                if (!attract) rscore <= rscore + 8'd1;
                                vx <= -VX0;
                                if (!attract && rscore + 8'd1 == WIN) mode <= G_OVER; else mode <= G_SERVE;
                            end else begin
                                if (!attract) lscore <= lscore + 8'd1;
                                vx <= VX0;
                                if (!attract && lscore + 8'd1 == WIN) mode <= G_OVER; else mode <= G_SERVE;
                            end
                            if (!attract) flash <= 5'd16;
                            wait_n <= 6'd45;
                        end
                        bx <= nbx;
                        by <= nby[10:0];
                    end
                endcase
            end
        end
    end

    // ---- the picture, a pixel at a time
    // score digits: 3 x 5 cells of 4 x 4 pixels, a row of three bits per line, the left cell in bit 2
    function [2:0] glyph(input [3:0] d, input [2:0] row);
        reg [14:0] g;
        begin
            case (d)
                4'd0: g = 15'b111_101_101_101_111;
                4'd1: g = 15'b010_110_010_010_111;
                4'd2: g = 15'b111_001_111_100_111;
                4'd3: g = 15'b111_001_011_001_111;
                4'd4: g = 15'b101_101_111_001_001;
                4'd5: g = 15'b111_100_111_001_111;
                4'd6: g = 15'b111_100_111_101_111;
                4'd7: g = 15'b111_001_010_010_010;
                4'd8: g = 15'b111_101_111_101_111;
                default: g = 15'b111_101_111_001_111;
            endcase
            glyph = g >> (3 * (4 - row));
        end
    endfunction

    // is (x, y) lit by digit d whose top left is (x0, 2)?
    function digit_on(input [7:0] px, input [6:0] py, input [7:0] x0, input [3:0] d);
        reg [7:0] cx;
        reg [6:0] cy;
        reg [2:0] bits;
        begin
            cx = px - x0;
            cy = py - 7'd2;
            bits = glyph(d, cy[4:2]);
            digit_on = px >= x0 && cx < 8'd12 && py >= 7'd2 && cy < 7'd20 && bits[2 - cx[3:2]];
        end
    endfunction

    // a score of 0..19 at (x0, 2), right-aligned to x0 + 27 (left: right = 1) or left-aligned from x0 (right = 0)
    function score_on(input [7:0] px, input [6:0] py, input [7:0] s, input [7:0] x0, input right);
        reg tens;
        reg [3:0] ones;
        begin
            tens = s >= 8'd10;
            ones = tens ? s - 8'd10 : s;
            if (right) score_on = digit_on(px, py, x0 + 8'd16, ones) || (tens && digit_on(px, py, x0, 4'd1));
            else score_on = tens ? digit_on(px, py, x0, 4'd1) || digit_on(px, py, x0 + 8'd16, ones) : digit_on(px, py, x0, ones);
        end
    endfunction

    wire signed [8:0] bxi_now = bx >>> 4;
    wire [6:0] byi_now = by[10:4];
    wire blink = mode == G_OVER && frames[4];
    wire on_line = y == 7'd24 || y == 7'd25 || y >= 7'd126;
    wire on_net = (x == 8'd79 || x == 8'd80) && y >= TOP && y <= BOT && !y[3];
    wire on_lbat = x >= LBAT_X && x < LBAT_X + 3 && y >= ly && y < ly + BAT_H;
    wire on_rbat = x >= RBAT_X && x < RBAT_X + 3 && y >= ry && y < ry + BAT_H;
    wire on_ball = mode == G_PLAY && $signed({1'b0, x}) >= bxi_now && $signed({1'b0, x}) < bxi_now + BALL &&
                   y >= byi_now && y < byi_now + BALL;
    wire on_score = (score_on(x, y, lscore, 8'd40, 1'b1) && !(blink && lscore == WIN)) ||
                    (score_on(x, y, rscore, 8'd92, 1'b0) && !(blink && rscore == WIN));

    localparam [15:0] BG = {5'd2, 6'd12, 5'd6};      // a dark green court
    localparam [15:0] FG = {5'd30, 6'd60, 5'd27};    // warm white
    localparam [15:0] DIM = {5'd12, 6'd30, 5'd13};   // the net and the lines
    always @(posedge clk)
        pixel <= (on_lbat || on_rbat || on_ball || on_score) ? FG : (on_line || on_net) ? DIM : BG;
endmodule
