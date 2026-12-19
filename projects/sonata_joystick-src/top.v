// Sonata joystick demo: steer a ball round the LCD with the joystick; pressing it changes the ball's colour.
// Bottom right, a compass lights the way the stick is pushed; top left, the five directions left, up, press, down, right
// (lit while pressed, sonata_board's js), and the same five on LEDs 0..4, so the wiring can be checked.  LEDs 5..7: the colour.
module top (
    input wire mainClk,
    input wire nrst,
    input wire [4:0] navSw,
    output wire [7:0] usrLed,
    output wire lcd_rst, lcd_dc, lcd_copi, lcd_clk, lcd_cs, lcd_backlight
);
    localparam LEFT = 0, UP = 1, PRESS = 2, DOWN = 3, RIGHT = 4;
    localparam [7:0] R = 8'd7;  // the ball's radius

    wire clk, rst;
    wire [4:0] js;
    reg [2:0] hue = 3'd0;
    wire l_rst, l_dc, l_copi, l_clk, l_cs, l_bl;
    sonata_board board (
        .mainClk(mainClk), .nrst(nrst), .navSw(navSw), .usrLed(usrLed), .clk(clk), .rst(rst), .js(js),
        .led({hue, js}),
        .l_rst(l_rst), .l_dc(l_dc), .l_copi(l_copi), .l_clk(l_clk), .l_cs(l_cs), .l_bl(l_bl),
        .lcd_rst(lcd_rst), .lcd_dc(lcd_dc), .lcd_copi(lcd_copi), .lcd_clk(lcd_clk), .lcd_cs(lcd_cs),
        .lcd_backlight(lcd_backlight));

    function [15:0] rgb(input [7:0] r, input [7:0] g, input [7:0] b);
        rgb = {r[7:3], g[7:2], b[7:3]};
    endfunction

    // ---- the ball, moved once a frame (~30 a second), 2 pixels a step
    reg [7:0] bx = 8'd80;
    reg [7:0] by = 8'd64;
    reg was_pressed = 1'b0;
    wire frame;
    always @(posedge clk) begin
        if (rst) begin
            bx <= 8'd80;
            by <= 8'd64;
            hue <= 3'd0;
        end else if (frame) begin
            if (js[LEFT] && bx > R + 1) bx <= bx - 8'd2;
            if (js[RIGHT] && bx < 8'd158 - R) bx <= bx + 8'd2;
            if (js[UP] && by > R + 1) by <= by - 8'd2;
            if (js[DOWN] && by < 8'd126 - R) by <= by + 8'd2;
            was_pressed <= js[PRESS];
            if (js[PRESS] && !was_pressed) hue <= hue + 3'd1;
        end
    end

    // ---- the picture, worked out from (x, y) as the pixel goes out
    wire [7:0] x;
    wire [6:0] y;
    wire signed [9:0] dx = $signed({2'b00, x}) - $signed({2'b00, bx});
    wire signed [9:0] dy = $signed({3'b000, y}) - $signed({2'b00, by});
    wire [19:0] d2 = dx * dx + dy * dy;
    wire ball = d2 <= R * R;
    wire shine = (dx + 10'sd3) * (dx + 10'sd3) + (dy + 10'sd3) * (dy + 10'sd3) <= 20'd4;

    function sq(input [7:0] px, input [7:0] py, input [7:0] cx, input [7:0] cy, input [7:0] h);
        sq = (px + h >= cx) && (px <= cx + h) && (py + h >= cy) && (py <= cy + h);
    endfunction
    // compass: four arrows round a centre button
    localparam [7:0] CX = 8'd136, CY = 8'd104;
    wire c_up = sq(x, {1'b0, y}, CX, CY - 8'd14, 8'd5);
    wire c_down = sq(x, {1'b0, y}, CX, CY + 8'd14, 8'd5);
    wire c_left = sq(x, {1'b0, y}, CX - 8'd14, CY, 8'd5);
    wire c_right = sq(x, {1'b0, y}, CX + 8'd14, CY, 8'd5);
    wire c_mid = sq(x, {1'b0, y}, CX, CY, 8'd5);
    // the five directions, js[0] (left) at the left
    wire [7:0] bit_q = (x - 8'd3) / 8'd12;
    wire [2:0] bit_i = bit_q[2:0];
    wire bit_box = (y >= 7'd3) && (y <= 7'd12) && (x >= 8'd3) && (x < 8'd62) && ((x - 8'd3) % 8'd12 < 8'd10);

    reg [15:0] ball_c;
    always @* case (hue)
        3'd0: ball_c = rgb(255, 140, 30);
        3'd1: ball_c = rgb(46, 230, 200);
        3'd2: ball_c = rgb(255, 80, 120);
        3'd3: ball_c = rgb(120, 200, 255);
        3'd4: ball_c = rgb(255, 230, 60);
        3'd5: ball_c = rgb(170, 120, 255);
        3'd6: ball_c = rgb(120, 255, 120);
        default: ball_c = rgb(255, 255, 255);
    endcase

    wire grid = (x[3:0] == 4'd0) || (y[3:0] == 4'd0);
    reg [15:0] pixel;
    always @* begin
        if (ball) pixel = shine ? rgb(255, 255, 255) : ball_c;
        else if (c_up) pixel = js[UP] ? rgb(46, 230, 200) : rgb(40, 52, 70);
        else if (c_down) pixel = js[DOWN] ? rgb(46, 230, 200) : rgb(40, 52, 70);
        else if (c_left) pixel = js[LEFT] ? rgb(46, 230, 200) : rgb(40, 52, 70);
        else if (c_right) pixel = js[RIGHT] ? rgb(46, 230, 200) : rgb(40, 52, 70);
        else if (c_mid) pixel = js[PRESS] ? rgb(255, 140, 30) : rgb(40, 52, 70);
        else if (bit_box) pixel = js[bit_i] ? rgb(255, 255, 255) : rgb(40, 52, 70);
        else if (grid) pixel = rgb(22, 40, 70);
        else pixel = rgb(10, 26, 51);
    end

    lcd_stream lcd (
        .clk(clk), .rst(rst), .x(x), .y(y), .pixel(pixel), .frame(frame),
        .lcd_rst(l_rst), .lcd_dc(l_dc), .lcd_copi(l_copi), .lcd_clk(l_clk), .lcd_cs(l_cs), .lcd_backlight(l_bl));
endmodule
