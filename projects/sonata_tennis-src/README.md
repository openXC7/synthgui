# Sonata Tennis

A ball-and-bat tennis game for the Sonata board, made as the first TV games were: no processor and no frame buffer.
`tennis.v` works out each pixel's colour as the LCD asks for it (`lcd_stream` gives the position and takes the colour two
clocks later) by comparing the position with the bats, the ball, the net, the lines and the score digits, and moves the
game on once a frame, between frames.  About 1,200 LUTs and 250 flip-flops; synthesis to UF2 in about 12 s.

- You are the left bat: the joystick up and down, 2 pixels a frame for the first four frames (for placing it), 4 up to a
  third of a second, then 6 (for crossing the court).
- The right bat is the machine.  It moves only once the ball is coming its way and past column 60, at no more than 2 pixels a
  frame, and aims with an error picked at each of your returns, so steep shots and the ends of its bat beat it.
- The ball leaves a bat at an angle set by where it hit and speeds up through a rally.  Each serve comes from the bat of whoever
  won the last point and crosses the whole court.
- First to 11 wins.  Until a game starts the machine plays both sides: a push of the stick starts one; after a game, a press.
- The LEDs show the score (yours in the high four bits) and all light for a moment at each point.

## Simulation

    sim/run.sh 60000000                          # the machine playing itself; end.ppm is the screen
    NAV_SCRIPT=game.nav sim/run.sh 240000000     # a game started by a push, with the left bat left still

There is no frame buffer to dump: the testbench keeps the colour the logic gives at each position the LCD is at, so a
screenshot is what the LCD is sent.  A script line is `CYCLE nav HEX` (active low: 1f nothing, 1b press, 0f up, 1e down) or
`CYCLE shot N`.  A frame is about 740,000 cycles and the program reads the stick once a frame.
