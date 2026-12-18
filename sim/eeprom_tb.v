/*
 * mach65 -- rtl/nes/nes_eeprom.v driven as sim/eeprom_host.c drives the
 * model: a page write of every byte, then one sequential read of them
 * all, on the 24C02 and the X24C01. Its bytes live in `mem` here, read a
 * clock later as the cartridge RAM is.
 * Sources: EEPROM-DS, NESDEV-MAP.
 */
`timescale 1ns/1ps
module eeprom_tb;
    reg clk = 0, rst = 1, c01 = 0, we = 0;
    reg [7:0] d = 0;
    wire line, mem_we;
    wire [7:0] mem_a, mem_d;
    reg [7:0] mem [0:255];
    reg [7:0] mem_q = 0;
    always #5 clk = ~clk;
    always @(posedge clk) begin
        if (mem_we) mem[mem_a] <= mem_d;
        mem_q <= mem[mem_a];
    end
    nes_eeprom dut (.clk(clk), .rst(rst), .c01(c01), .we(we), .d(d), .line(line),
                    .mem_a(mem_a), .mem_we(mem_we), .mem_d(mem_d), .mem_q(mem_q));

    // one write of 800Dh, then a few clocks as between the processor's
    task w(input scl, input sda, input rd);
        begin
            @(negedge clk) d = {rd, sda, scl, 5'd0}; we = 1;
            @(negedge clk) we = 0;
            repeat (3) @(negedge clk);
        end
    endtask
    task start; begin w(0,1,0); w(1,1,0); w(1,0,0); w(0,0,0); end endtask
    task stop;  begin w(0,0,0); w(1,0,0); w(1,1,0); w(0,1,0); end endtask
    integer i, a, v, ok, bad, fails, n, pg;
    reg b;
    task send(input [7:0] byte_, input lsb);
        begin
            for (i = 0; i < 8; i = i + 1) begin
                b = lsb ? byte_[i] : byte_[7 - i];
                w(0,b,0); w(1,b,0); w(0,b,0);
            end
            w(0,1,1); w(1,1,1); ok = ok & !line; w(0,1,1);
        end
    endtask
    task recv(input lsb, input ack);
        begin
            v = 0;
            for (i = 0; i < 8; i = i + 1) begin
                w(0,1,1); w(1,1,1);
                if (lsb) v = v | (line << i); else v = (v << 1) | line;
                w(0,1,1);
            end
            w(0,!ack,0); w(1,!ack,0); w(0,!ack,0);
        end
    endtask

    integer c;
    initial begin
        fails = 0;
        for (c = 0; c < 2; c = c + 1) begin
            c01 = c; bad = 0; n = c ? 128 : 256; pg = c ? 4 : 8;
            for (a = 0; a < 256; a = a + 1) mem[a] = 8'h00;
            rst = 1; repeat (4) @(negedge clk); rst = 0;
            for (a = 0; a < n; a = a + pg) begin
                start; ok = 1;
                if (!c) begin send(8'ha0, 0); send(a, 0); end else send(a, 1);
                for (v = 0; v < pg; v = v + 1) send(((a + v) * 7 + 3) & 255, c);
                stop;
                if (!ok) begin $display("%s: no acknowledge writing %0d", c ? "X24C01" : "24C02", a); bad = 1; end
            end
            start; ok = 1;
            if (!c) begin send(8'ha0, 0); send(0, 0); start; send(8'ha1, 0); end else send(8'h80, 1);
            for (a = 0; a < n; a = a + 1) begin
                recv(c, a < n - 1);
                if (v != ((a * 7 + 3) & 255) && !bad) begin
                    $display("%s: byte %0d read %02x", c ? "X24C01" : "24C02", a, v); bad = 1;
                end
            end
            stop;
            $display("eeprom gateware %s: %s", c ? "X24C01" : "24C02", bad ? "FAILED" : "ok");
            fails = fails + bad;
        end
        if (fails) $fatal(1, "eeprom gateware: FAILED");
        $finish;
    end
endmodule
