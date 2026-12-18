// Sonata board plumbing shared by the joystick and game projects: the 25 MHz clock and reset, the joystick
// synchronised and made active high, eight LEDs, and the LCD's pins.
//
// The joystick's five contacts are pulled up, so a pressed one reads 0.  `js` is 1 while pressed, by direction as
// the board is held for this LCD orientation (lcd_init_rom's MADCTL 0xA8): 0 left, 1 up, 2 press, 3 down, 4 right.
// sonata-software names navSw 0 left, 1 up, 3 down, 4 right for the board held a quarter-turn round; seen from
// here, pushing navSw[4]'s way is up and navSw[1]'s is left, so js is navSw turned by a quarter: left = navSw[1],
// up = navSw[4], press = navSw[2], down = navSw[0], right = navSw[3].
module sonata_board (
    input wire mainClk,
    input wire nrst,
    input wire [4:0] navSw,
    output wire [7:0] usrLed,
    output wire clk,
    output wire rst,
    output reg [4:0] js,
    input wire [7:0] led,
    input wire l_rst, l_dc, l_copi, l_clk, l_cs, l_bl,
    output wire lcd_rst, lcd_dc, lcd_copi, lcd_clk, lcd_cs, lcd_backlight
);
    wire clk_raw, nrst_buf;
    wire [4:0] nav;
    IBUF ibuf_clk (.I(mainClk), .O(clk_raw));
    BUFG bufg (.I(clk_raw), .O(clk));
    IBUF ibuf_rst (.I(nrst), .O(nrst_buf));
    assign rst = ~nrst_buf;

    IBUF ib_n0 (.I(navSw[0]), .O(nav[0]));
    IBUF ib_n1 (.I(navSw[1]), .O(nav[1]));
    IBUF ib_n2 (.I(navSw[2]), .O(nav[2]));
    IBUF ib_n3 (.I(navSw[3]), .O(nav[3]));
    IBUF ib_n4 (.I(navSw[4]), .O(nav[4]));
    reg [4:0] nav_m = 5'h1f;
    always @(posedge clk) begin
        nav_m <= nav;
        js <= ~{nav_m[3], nav_m[0], nav_m[2], nav_m[4], nav_m[1]};  // {right, down, press, up, left}
    end

    OBUF ob_l0 (.I(led[0]), .O(usrLed[0]));
    OBUF ob_l1 (.I(led[1]), .O(usrLed[1]));
    OBUF ob_l2 (.I(led[2]), .O(usrLed[2]));
    OBUF ob_l3 (.I(led[3]), .O(usrLed[3]));
    OBUF ob_l4 (.I(led[4]), .O(usrLed[4]));
    OBUF ob_l5 (.I(led[5]), .O(usrLed[5]));
    OBUF ob_l6 (.I(led[6]), .O(usrLed[6]));
    OBUF ob_l7 (.I(led[7]), .O(usrLed[7]));

    OBUF o_rst (.I(l_rst), .O(lcd_rst));
    OBUF o_dc (.I(l_dc), .O(lcd_dc));
    OBUF o_copi (.I(l_copi), .O(lcd_copi));
    OBUF o_clk (.I(l_clk), .O(lcd_clk));
    OBUF o_cs (.I(l_cs), .O(lcd_cs));
    OBUF o_bl (.I(l_bl), .O(lcd_backlight));
endmodule
