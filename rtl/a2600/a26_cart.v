/*
 * mach65 2600 -- the cartridge's logic: which part of the image
 * answers, the bank switching (2K, 4K, F8, F6, F4, FA, E0, E7, 3F, F0),
 * and the extra memory of the Superchip (128 bytes), FA (256) and E7
 * (1 KB and 4 x 256). The image is outside, on the ROM port: `rom_addr`
 * is good for the whole processor cycle (it follows from the cycle's
 * address and the state before it) and the byte is wanted by its end.
 * The model's cart() (model/a2600.c) is this.
 *
 * `acc` with the processor's access, when A12 is high; `wr3f` with a
 * write to $00-$3F (3F's register, beside the TIA).
 *
 * The cartridge's RAM is one block RAM, read a clock after its address
 * (the processor's address stands for the whole cycle, some 20 clocks,
 * before the access that uses the byte).
 *
 * Sources: A26-FACTS cartridge.md (1 the window, 2 the boards, 3 and 4
 * the hotspots and when the new bank answers, 6 the Superchip, 7 FA,
 * 8 the power-on bank); HORTON (E0, E7, 3F, F0); 2K6SPECS (3F).
 */
`default_nettype none
module a26_cart (
    input  wire        clk,
    input  wire        rst,
    input  wire [3:0]  scheme,      // 0 2K, 1 4K, 2 F8, 3 F6, 4 F4, 5 FA, 6 E0, 7 E7, 8 3F, 9 F0
    input  wire        sc,          // the Superchip
    input  wire [2:0]  size2k,      // log2 of the image's size in 2 KB (3F's slices)
    input  wire        acc,
    input  wire        we,
    input  wire [11:0] off,
    input  wire [7:0]  wdata,
    input  wire [7:0]  bus,
    input  wire        wr3f,
    output reg  [15:0] rom_addr,
    input  wire [7:0]  rom_data,
    output reg  [7:0]  q
);
    localparam S2K = 4'd0, S4K = 4'd1, SF8 = 4'd2, SF6 = 4'd3, SF4 = 4'd4, SFA = 4'd5,
               SE0 = 4'd6, SE7 = 4'd7, S3F = 4'd8, SF0 = 4'd9;

    reg [3:0] bank;                 // the 4 KB bank; E7's 2 KB one; 3F's slice
    reg [2:0] sl0, sl1, sl2;        // E0's slices
    reg       e7_ram;
    reg [1:0] e7_sel;
    reg [7:0] cram [0:2047];
    reg [7:0] cram_q;

    // the hotspot at this offset: bit 4 there is one; 3:0 what it selects
    reg [4:0] hot;
    wire [3:0] lo8 = off[3:0] - 4'd8, lo6 = off[3:0] - 4'd6, lo4 = off[3:0] - 4'd4;
    always @(*) begin
        hot = 5'd0;
        case (scheme)
        SF8: if (off == 12'hff8 || off == 12'hff9) hot = {2'b10, lo8[2:0]};
        SF6: if (off >= 12'hff6 && off <= 12'hff9) hot = {2'b10, lo6[2:0]};
        SF4: if (off >= 12'hff4 && off <= 12'hffb) hot = {2'b10, lo4[2:0]};
        SFA: if (off >= 12'hff8 && off <= 12'hffa) hot = {2'b10, lo8[2:0]};
        SE0: if (off >= 12'hfe0 && off <= 12'hff7) hot = {2'b10, off[2:0]};   // (the window: e0_win)
        SE7: if (off >= 12'hfe0 && off <= 12'hfe7) hot = {2'b10, off[2:0]};
             else if (off >= 12'hff8 && off <= 12'hffb) hot = {3'b110, off[1:0]};
        SF0: if (off == 12'hff0) hot = {1'b1, bank + 4'd1};
        default: ;
        endcase
    end
    // E0: $FE0-$FE7 window 0, $FE8-$FEF window 1, $FF0-$FF7 window 2; the slice is off[2:0]
    wire [1:0] e0_win = off[4:3];           // $FE0: 00, $FE8: 01, $FF0: 10
    wire       fa = (scheme == SFA);
    wire       bank4 = (scheme == SF8 || scheme == SF6 || scheme == SF4 || scheme == SFA || scheme == SF0);
    // the bank the access reads: a hotspot's new one (cartridge.md 4), but FA's
    wire [3:0] rbank = (hot[4] && !fa && bank4) ? hot[3:0] : bank;
    wire [3:0] last2k = (4'd1 << size2k) - 4'd1;

    always @(*) begin
        case (scheme)
        S2K: rom_addr = {5'd0, off[10:0]};
        S4K: rom_addr = {4'd0, off};
        SE0: rom_addr = {3'd0, (off[11:10] == 2'd3) ? 3'd7 : (off[11:10] == 2'd0) ? sl0 : (off[11:10] == 2'd1) ? sl1 : sl2, off[9:0]};
        SE7: rom_addr = {2'd0, off[11] ? 3'd7 : bank[2:0], off[10:0]};
        S3F: rom_addr = {1'd0, off[11] ? last2k : bank, off[10:0]};
        default: rom_addr = {rbank, off};
        endcase
    end

    // the RAM: which byte, and whether this offset is a write port or a read port
    reg        wport, rport;
    reg [10:0] cidx;
    always @(*) begin
        wport = 1'b0; rport = 1'b0; cidx = {3'd0, off[7:0]};
        if (scheme == SE7) begin
            if (!off[11] && e7_ram) begin
                wport = !off[10]; rport = off[10]; cidx = {1'b0, off[9:0]};
            end else if (off[11:9] == 3'b100) begin
                wport = !off[8]; rport = off[8]; cidx = {1'b1, e7_sel, off[7:0]};
            end
        end else if (sc) begin
            wport = (off < 12'h080); rport = (off >= 12'h080 && off < 12'h100); cidx = {4'd0, off[6:0]};
        end else if (fa) begin
            wport = (off < 12'h100); rport = (off >= 12'h100 && off < 12'h200); cidx = {3'd0, off[7:0]};
        end
    end

    always @(*) begin
        if (hot[4] && fa) q = rom_data;
        else if (wport) q = bus;
        else if (rport) q = we ? bus : cram_q;
        else q = rom_data;
    end

    always @(posedge clk) begin
        cram_q <= cram[cidx];
        if (acc && wport) cram[cidx] <= we ? wdata : bus;
    end

    always @(posedge clk) begin
        if (rst) begin
            // the power-on state (model/a2600.c a2600_board): the last 4 KB bank; 3F its last slice
            bank <= (scheme == SF8) ? 4'd1 : (scheme == SF6) ? 4'd3 : (scheme == SF4) ? 4'd7 :
                    (scheme == SFA) ? 4'd2 : (scheme == SF0) ? 4'd15 : (scheme == S3F) ? last2k : 4'd0;
            sl0 <= 3'd0; sl1 <= 3'd1; sl2 <= 3'd2;
            e7_ram <= 1'b0; e7_sel <= 2'd0;
        end else begin
            if (acc && hot[4]) begin
                case (scheme)
                SFA: if (we ? wdata[0] : rom_data[0]) bank <= hot[3:0];
                SE0: case (e0_win)
                     2'd0: sl0 <= off[2:0];
                     2'd1: sl1 <= off[2:0];
                     default: sl2 <= off[2:0];
                     endcase
                SE7: if (!hot[3]) begin
                         if (hot[2:0] == 3'd7) e7_ram <= 1'b1;
                         else begin bank <= {1'b0, hot[2:0]}; e7_ram <= 1'b0; end
                     end else e7_sel <= hot[1:0];
                default: bank <= hot[3:0];
                endcase
            end
            if (wr3f && scheme == S3F)
                bank <= wdata[3:0] & last2k;
        end
    end
endmodule
`default_nettype wire
