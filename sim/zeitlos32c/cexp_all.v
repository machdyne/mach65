// mach65 -- every 16-bit parcel through zeitlos32_cexp, as hex, one a line
// Sources: none.
module cexp_all;
	reg [15:0] c; wire [31:0] i; integer n;
	zeitlos32_cexp x (.c(c), .i(i));
	initial begin
		for (n = 0; n < 65536; n = n + 1) begin c = n; #1; $display("%04x %08x", c, i); end
		$finish;
	end
endmodule
