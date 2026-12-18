// Does a distributed (LUT) RAM read back what was put in it?  The companion of
// bramtest.v's bram_case for the memories the mapper builds from LUTs: a
// synchronous-read memory of up to --map-only-bram-threshold words (512 by
// default).  One shape per instance, the same address/complement pattern, the
// same one-cycle-behind check; MODE picks the mapper path under test:
//
//   0  one write port, one read port at another address: RAM64X1D, 64 words a
//      cell, the blocks chosen by a LUT mux on the upper read-address bits
//   1  ROM, initialised and never written: RAM256X1S with the pattern in INIT
//   2  one address for writing and reading (single port): RAM256X1S, written
//   3  32 bits written a byte at a time: everything first, then bytes 1 and 3
//      again with the complement.  Each byte has to keep to its own write
//      enable, so the words read back mix the two passes.  Over 4096 bits
//      (256 words): a smaller array written in parts is kept as registers.
`default_nettype none

module lut_case #(
	parameter integer WIDTH = 8,
	parameter integer AW    = 9,       // depth = 1 << AW
	parameter integer MODE  = 0
) (
	input  wire clk,
	input  wire rst,
	output reg  done,
	output reg  ok,
	output reg [WIDTH-1:0] badbits
);
	localparam integer DEPTH = 1 << AW;
	localparam integer BYTES = (WIDTH + 7) / 8;

	function [WIDTH-1:0] pattern(input [AW-1:0] a);
		reg [63:0] w;
		begin
			w = {~{32'd0, a}, {32'd0, a}} ^ {2{WIDTH[31:0] + MODE[31:0], 32'h9e3779b9}};
			pattern = w[WIDTH-1:0];
		end
	endfunction
	// MODE 3: the complement in bytes 1 and 3 (the second pass), the first
	// pass's pattern in bytes 0 and 2
	function [WIDTH-1:0] want(input [AW-1:0] a);
		integer k;
		reg [WIDTH-1:0] p;
		begin
			p = pattern(a);
			if (MODE == 3)
				for (k = 0; k < WIDTH; k = k + 1)
					if ((k / 8) % 2 == 1) p[k] = ~p[k];
			want = p;
		end
	endfunction

	reg [WIDTH-1:0] mem [0:DEPTH-1];
	integer i;
	initial
		if (MODE == 1)
			for (i = 0; i < DEPTH; i = i + 1) mem[i] = pattern(i[AW-1:0]);

	reg [AW-1:0]    a_addr, b_addr;
	reg             a_we;
	reg [BYTES-1:0] a_be;
	reg [WIDTH-1:0] a_data;
	reg [WIDTH-1:0] b_q;

	generate
		if (MODE == 2) begin : g_sp
			// one address: a_addr while writing, b_addr while reading
			wire [AW-1:0] addr = a_we ? a_addr : b_addr;
			always @(posedge clk) begin
				if (a_we) mem[addr] <= a_data;
				b_q <= mem[addr];
			end
		end else if (MODE == 3) begin : g_bytes
			// one block, a write per byte under its enable (WIDTH 32)
			always @(posedge clk) begin
				if (a_we && a_be[0]) mem[a_addr][7:0]   <= a_data[7:0];
				if (a_we && a_be[1]) mem[a_addr][15:8]  <= a_data[15:8];
				if (a_we && a_be[2]) mem[a_addr][23:16] <= a_data[23:16];
				if (a_we && a_be[3]) mem[a_addr][31:24] <= a_data[31:24];
				b_q <= mem[b_addr];
			end
		end else begin : g_1w1r
			always @(posedge clk) begin
				if (a_we && MODE != 1) mem[a_addr] <= a_data;
				b_q <= mem[b_addr];
			end
		end
	endgenerate

	localparam [1:0] S_FILL = 2'd0, S_READ = 2'd1, S_DONE = 2'd2;
	reg [1:0]  state;
	reg        pass2;   // MODE 3: the second, partial write pass
	reg [AW:0] idx;
	reg [AW-1:0] addr_d1;
	reg        presenting, valid_d1;

	always @(posedge clk) begin
		if (rst) begin
			state      <= MODE == 1 ? S_READ : S_FILL;
			pass2      <= 1'b0;
			idx        <= 0;
			a_we       <= 1'b0;
			presenting <= 1'b0;
			valid_d1   <= 1'b0;
			done       <= 1'b0;
			ok         <= 1'b1;
			badbits    <= {WIDTH{1'b0}};
		end else begin
			a_we       <= 1'b0;
			presenting <= 1'b0;
			addr_d1    <= b_addr;
			valid_d1   <= presenting;
			case (state)
				S_FILL: begin
					a_addr <= idx[AW-1:0];
					a_data <= pass2 ? ~pattern(idx[AW-1:0]) : pattern(idx[AW-1:0]);
					a_be   <= pass2 ? {(BYTES + 1) / 2{2'b10}} : {BYTES{1'b1}};
					a_we   <= 1'b1;
					if (idx == DEPTH - 1) begin
						idx <= 0;
						if (MODE == 3 && !pass2) pass2 <= 1'b1;
						else state <= S_READ;
					end else idx <= idx + 1'b1;
				end
				S_READ: begin
					b_addr     <= idx[AW-1:0];
					presenting <= 1'b1;
					if (idx == DEPTH - 1) begin
						idx   <= DEPTH;
						state <= S_DONE;
					end else idx <= idx + 1'b1;
				end
				default:
					if (!valid_d1 && !presenting) done <= 1'b1;
			endcase
			if (valid_d1 && b_q !== want(addr_d1)) begin
				ok      <= 1'b0;
				badbits <= badbits | (b_q ^ want(addr_d1));
			end
		end
	end
endmodule

`default_nettype wire
