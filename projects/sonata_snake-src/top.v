// Sonata Snake: steer the snake with the joystick to eat the red food; it grows, and speeds up, with each one.
// Running into the edge or itself ends the game; press the stick to play (again).  The score is on the top line and,
// in binary, on the LEDs.
//
// The field is 20 x 15 cells of 8 x 8 pixels under a line of text.  Each cell holds whether the snake is in it and,
// if so, which way the snake went from it (0 right, 1 down, 2 left, 3 up), so the tail can follow the body without
// a list of positions.  The picture is worked out pixel by pixel as it goes to the LCD (lcd_stream): no frame buffer.
module top (
    input wire mainClk,
    input wire nrst,
    input wire [4:0] navSw,
    output wire [7:0] usrLed,
    output wire lcd_rst, lcd_dc, lcd_copi, lcd_clk, lcd_cs, lcd_backlight
);
    localparam LEFT = 0, UP = 1, PRESS = 2, DOWN = 3, RIGHT = 4;  // joystick contacts (sonata_board)
    localparam [1:0] D_R = 2'd0, D_D = 2'd1, D_L = 2'd2, D_U = 2'd3;
    localparam W = 20, H = 15, N = W * H;

    wire clk, rst;
    wire [4:0] js;
    reg [7:0] score = 8'd0;
    wire l_rst, l_dc, l_copi, l_clk, l_cs, l_bl;
    sonata_board board (
        .mainClk(mainClk), .nrst(nrst), .navSw(navSw), .usrLed(usrLed), .clk(clk), .rst(rst), .js(js),
        .led(score),
        .l_rst(l_rst), .l_dc(l_dc), .l_copi(l_copi), .l_clk(l_clk), .l_cs(l_cs), .l_bl(l_bl),
        .lcd_rst(lcd_rst), .lcd_dc(lcd_dc), .lcd_copi(lcd_copi), .lcd_clk(lcd_clk), .lcd_cs(lcd_cs),
        .lcd_backlight(lcd_backlight));

    function [15:0] rgb(input [7:0] r, input [7:0] g, input [7:0] b);
        rgb = {r[7:3], g[7:2], b[7:3]};
    endfunction
    function [8:0] idx(input [4:0] cx, input [3:0] cy);
        idx = {1'b0, cy, 4'b0} + {3'b0, cy, 2'b0} + {4'b0, cx};  // cy * 20 + cx
    endfunction

    // ---- the game
    reg [N-1:0] occ = {N{1'b0}};
    reg [2*N-1:0] way = {2*N{1'b0}};
    reg [4:0] hx = 5'd10, tx = 5'd8, fx = 5'd15;
    reg [3:0] hy = 4'd7, ty = 4'd7, fy = 4'd7;
    reg [1:0] cur = D_R, want = D_R;
    reg alive = 1'b0, played = 1'b0, food_ok = 1'b1, was_pressed = 1'b0, init = 1'b1;
    reg [3:0] wait_n = 4'd0;
    reg [11:0] bcd = 12'h000;
    reg [15:0] lfsr = 16'hACE1;
    wire frame;

    reg [4:0] nx;
    reg [3:0] ny;
    reg out;
    always @* begin
        nx = hx;
        ny = hy;
        out = 1'b0;
        case (want)
            D_R: begin nx = hx + 5'd1; out = (hx == W - 1); end
            D_D: begin ny = hy + 4'd1; out = (hy == H - 1); end
            D_L: begin nx = hx - 5'd1; out = (hx == 0); end
            default: begin ny = hy - 4'd1; out = (hy == 0); end
        endcase
    end
    wire [8:0] hidx = idx(hx, hy), nidx = idx(nx, ny), tidx = idx(tx, ty);
    wire [1:0] tway = way[2 * tidx +: 2];
    wire eat = (nx == fx) && (ny == fy);
    // a new place for the food, from the LFSR, taken when it is free
    wire [4:0] cfx = lfsr[4:0];
    wire [3:0] cfy = lfsr[8:5];
    wire [8:0] cidx = idx(cfx, cfy);
    // frames between steps: faster as the score goes up
    wire [3:0] period = (score < 8'd4) ? 4'd5 : (score < 8'd10) ? 4'd4 : (score < 8'd20) ? 4'd3 : 4'd2;
    function [11:0] bcd_inc(input [11:0] b);
        reg [3:0] d0, d1, d2;
        begin
            d0 = b[3:0]; d1 = b[7:4]; d2 = b[11:8];
            if (d0 == 4'd9) begin
                d0 = 4'd0;
                if (d1 == 4'd9) begin d1 = 4'd0; d2 = (d2 == 4'd9) ? 4'd0 : d2 + 4'd1; end
                else d1 = d1 + 4'd1;
            end else d0 = d0 + 4'd1;
            bcd_inc = {d2, d1, d0};
        end
    endfunction

    always @(posedge clk) begin
        lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
        if (rst || init) begin  // a three-cell snake in the middle, heading right
            init <= 1'b0;
            occ <= {N{1'b0}};
            way <= {2*N{1'b0}};
            occ[idx(5'd8, 4'd7)] <= 1'b1;
            occ[idx(5'd9, 4'd7)] <= 1'b1;
            occ[idx(5'd10, 4'd7)] <= 1'b1;
            hx <= 5'd10; hy <= 4'd7;
            tx <= 5'd8; ty <= 4'd7;
            fx <= 5'd15; fy <= 4'd7;
            food_ok <= 1'b1;
            cur <= D_R; want <= D_R;
            wait_n <= 4'd0;
            if (rst) begin
                alive <= 1'b0;
                played <= 1'b0;
                score <= 8'd0;
                bcd <= 12'h000;
            end
        end else if (frame) begin
            was_pressed <= js[PRESS];
            if (!alive) begin
                if (js[PRESS] && !was_pressed) begin  // a new game
                    init <= 1'b1;
                    alive <= 1'b1;
                    played <= 1'b1;
                    score <= 8'd0;
                    bcd <= 12'h000;
                end
            end else begin
                // the way to go next: never straight back
                if (js[UP] && cur != D_D) want <= D_U;
                else if (js[DOWN] && cur != D_U) want <= D_D;
                else if (js[LEFT] && cur != D_R) want <= D_L;
                else if (js[RIGHT] && cur != D_L) want <= D_R;
                if (wait_n != 4'd0) wait_n <= wait_n - 4'd1;
                else begin
                    wait_n <= period - 4'd1;
                    if (out || occ[nidx]) alive <= 1'b0;
                    else begin
                        way[2 * hidx +: 2] <= want;
                        cur <= want;
                        hx <= nx;
                        hy <= ny;
                        if (eat) begin
                            score <= score + 8'd1;
                            bcd <= bcd_inc(bcd);
                            food_ok <= 1'b0;
                        end else begin
                            occ[tidx] <= 1'b0;
                            case (tway)
                                D_R: tx <= tx + 5'd1;
                                D_D: ty <= ty + 4'd1;
                                D_L: tx <= tx - 5'd1;
                                default: ty <= ty - 4'd1;
                            endcase
                        end
                        occ[nidx] <= 1'b1;
                    end
                end
            end
        end else if (!food_ok && cfx < W && cfy < H && !occ[cidx]) begin
            fx <= cfx;
            fy <= cfy;
            food_ok <= 1'b1;
        end
    end

    // ---- the picture
    wire [7:0] x;
    wire [6:0] y;
    wire [4:0] cx = x[7:3];
    wire [3:0] cy = y[6:3] - 4'd1;  // the field starts under the text line
    wire [2:0] px = x[2:0], py = y[2:0];
    wire text = (y[6:3] == 4'd0);
    wire [8:0] pidx = idx(cx, cy);
    wire snake = !text && occ[pidx];
    wire head = (cx == hx) && (cy == hy);
    wire food = food_ok && (cx == fx) && (cy == fy);
    wire inner = (px != 3'd7) && (py != 3'd7);
    wire round = !((px == 3'd0 || px == 3'd6) && (py == 3'd0 || py == 3'd6));  // the corners off

    // the text line: 20 characters
    localparam [8*20-1:0] T_PLAY = "SNAKE      SCORE    ";
    localparam [8*20-1:0] T_OVER = "GAME OVER  SCORE    ";
    localparam [8*20-1:0] T_START = "PRESS STICK TO PLAY ";
    reg [7:0] ch;
    always @* begin
        if (!alive && !played) ch = T_START[(19 - cx) * 8 +: 8];
        else if (cx == 5'd17) ch = {4'h3, bcd[11:8]};
        else if (cx == 5'd18) ch = {4'h3, bcd[7:4]};
        else if (cx == 5'd19) ch = {4'h3, bcd[3:0]};
        else ch = alive ? T_PLAY[(19 - cx) * 8 +: 8] : T_OVER[(19 - cx) * 8 +: 8];
    end
    wire [7:0] f_q;  // read a clock after (x, y) moves, well before lcd_stream takes the pixel
    lcd_font font (.clk(clk), .ch(ch[6:0]), .row(py), .q(f_q));

    reg [15:0] pixel;
    always @* begin
        if (text) pixel = f_q[px] ? (alive || !played ? rgb(255, 255, 255) : rgb(255, 90, 90)) : rgb(0, 0, 0);
        else if (snake && inner && round)
            pixel = !alive && played ? rgb(230, 60, 60) : head ? rgb(200, 255, 80) : rgb(46, 200, 110);
        else if (food && inner && round) pixel = rgb(255, 70, 60);
        else pixel = (cx[0] ^ cy[0]) ? rgb(14, 30, 56) : rgb(10, 24, 46);
    end

    lcd_stream lcd (
        .clk(clk), .rst(rst), .x(x), .y(y), .pixel(pixel), .frame(frame),
        .lcd_rst(l_rst), .lcd_dc(l_dc), .lcd_copi(l_copi), .lcd_clk(l_clk), .lcd_cs(l_cs), .lcd_backlight(l_bl));
endmodule
