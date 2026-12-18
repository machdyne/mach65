/*
 * mach65 NES -- Bandai's serial EEPROM: a 24C02 (256 bytes) or an
 * X24C01 (128 bytes), driven by the processor's writes of 800Dh (bit 5
 * the clock, 6 the data, 7 letting go of the data to read) and read at
 * 6000h-7FFFh, bit 4. Its bytes are kept in the cartridge RAM's first
 * bytes (mem_*), so that they are saved as a battery's RAM is.
 * model/nes_cart.h (ee_wr) says how the transfers go; this is the same,
 * a write at a time.
 *
 * The byte the chip sends next is read from the memory at its address,
 * which only a write here moves: `mem_a` is the address all along, and
 * `mem_q` its byte, a clock later.
 *
 * Sources: NESDEV-MAP (mapper 16 and 159: the register and the read),
 * EEPROM-DS (the parts' data sheets: start, stop, the bytes, the
 * acknowledges, the pages).
 */
`default_nettype none
module nes_eeprom (
    input  wire       clk,
    input  wire       rst,
    input  wire       c01,          // the X24C01
    input  wire       we,           // a write of 800Dh, in its clock
    input  wire [7:0] d,
    output wire       line,         // the data line as the processor reads it
    output wire [7:0] mem_a,
    output wire       mem_we,
    output wire [7:0] mem_d,
    input  wire [7:0] mem_q
);
    localparam IDLE = 4'd0, DEV = 4'd1, ADDR = 4'd2, WADDR = 4'd3, WRITE = 4'd4, READ = 4'd5,
               ACK = 4'd6, ACKED = 4'd7, DONE = 4'd8;
    reg       scl, sda, out;
    reg [3:0] state, nextst, bits;
    reg [7:0] sh, addr;          // the byte coming in or going out; the address

    assign line = out & sda;
    wire scl_n  = d[5];
    wire host   = d[7] ? 1'b1 : d[6];
    wire was    = out & sda;
    wire now    = out & host;
    wire start  = scl && scl_n && was && !now;
    wire stop   = scl && scl_n && !was && now;
    wire rise   = !scl && scl_n;
    wire fall   = scl && !scl_n;
    wire recv   = state == DEV || state == ADDR || state == WADDR || state == WRITE;
    wire [7:0] sh_in = c01 ? (sh | ({7'd0, now} << bits[2:0])) : {sh[6:0], now};
    wire got8   = rise && recv && bits == 4'd7;
    wire [7:0] page_inc = c01 ? {addr[7:2], addr[1:0] + 2'd1} : {addr[7:3], addr[2:0] + 3'd1};
    assign mem_a  = addr;
    assign mem_we = we && got8 && state == WRITE;
    assign mem_d  = sh_in;

    // a read's next bit out, at a fall: the byte is loaded with the first
    wire [7:0] rbyte = (bits == 4'd0) ? mem_q : sh;
    wire       rbit  = c01 ? rbyte[bits[2:0]] : rbyte[3'd7 - bits[2:0]];

    always @(posedge clk) begin
        if (rst) begin
            scl <= 1'b0; sda <= 1'b1; out <= 1'b1; state <= IDLE; nextst <= IDLE; bits <= 4'd0; sh <= 8'd0; addr <= 8'd0;
        end else if (we) begin
            scl <= scl_n; sda <= host;
            if (start) begin
                state <= c01 ? ADDR : DEV; bits <= 4'd0; sh <= 8'd0; out <= 1'b1;
            end else if (stop) begin
                state <= IDLE; out <= 1'b1;
            end else if (rise) begin
                if (recv) begin
                    sh <= sh_in;
                    bits <= bits + 4'd1;
                    if (bits == 4'd7) begin
                        state <= ACK;
                        case (state)
                        DEV:   begin nextst <= sh_in[7:4] == 4'ha ? (sh_in[0] ? READ : WADDR) : DONE; if (sh_in[7:4] != 4'ha) state <= DONE; end
                        ADDR:  begin addr <= {1'b0, sh_in[6:0]}; nextst <= sh_in[7] ? READ : WRITE; end
                        WADDR: begin addr <= sh_in; nextst <= WRITE; end
                        default: begin addr <= page_inc; nextst <= WRITE; end
                        endcase
                    end
                end else if (state == READ && bits == 4'd9) begin
                    if (!now) begin addr <= c01 ? {1'b0, addr[6:0] + 7'd1} : addr + 8'd1; bits <= 4'd0; end
                    else state <= DONE;
                end
            end else if (fall) begin
                case (state)
                ACK: begin out <= 1'b0; state <= ACKED; end
                ACKED: begin
                    state <= nextst; sh <= 8'd0;
                    if (nextst == READ) begin out <= c01 ? mem_q[0] : mem_q[7]; sh <= mem_q; bits <= 4'd1; end
                    else begin out <= 1'b1; bits <= 4'd0; end
                end
                READ:
                    if (bits < 4'd8) begin out <= rbit; sh <= rbyte; bits <= bits + 4'd1; end
                    else if (bits == 4'd8) begin out <= 1'b1; bits <= 4'd9; end
                default: ;
                endcase
            end
        end
    end
endmodule
`default_nettype wire
