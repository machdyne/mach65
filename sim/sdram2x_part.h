// mach65 -- an SDRAM at a quarter of a pixel clock's resolution, with
// the data sheet's times in nanoseconds, for the benches of
// sh_sdram2x (sdram2x_tb.cpp, snes_sys_tb.cpp). The part's clock is
// clk2 inverted: call clock() at clk2's falling edges, after the
// gateware has seen that edge, then put dq() on the pins.
// Sources: the SDRAM parts' data sheets (the times; as remembered,
// see sh_sdram2x.v).
#ifndef M65_SDRAM2X_PART_H
#define M65_SDRAM2X_PART_H
#include <cstdio>
#include <cstdint>
#include <vector>
static const double STEP = 1e9 / 25200000.0 / 4;     // ns
static const double tRCD = 18, tRP = 18, tRAS = 42, tRC = 60, tRFC = 60, tWR = 15, tRRD = 12;

template <class TOP> struct Part {
    std::vector<uint16_t> mem = std::vector<uint16_t>(1 << 24, 0x5a5a);
    double act_t[4] = { -1e9, -1e9, -1e9, -1e9 }, pre_t[4] = { -1e9, -1e9, -1e9, -1e9 }, wr_t[4] = { -1e9, -1e9, -1e9, -1e9 };
    int row[4] = { -1, -1, -1, -1 };
    double ref_t = -1e9, any_act = -1e9, last_ref = 0, max_gap = 0;
    long errors = 0, refs = 0, reads = 0, writes = 0; int init_refs = 0; bool mode = false; double first = -1;
    long rd_edge = -1; uint16_t rd_word = 0;      // the part's edge count of a READ
    long edge = 0;
    void err(double t, const char *m) { if (errors++ < 10) printf("sdram, %.1f ns: %s\n", t, m); }
    // at the part's rising edge (an odd step)
    void clock(TOP *top, double t) {
        edge++;
        int cmd = top->sd_cs_n ? 7 : (top->sd_ras_n << 2) | (top->sd_cas_n << 1) | top->sd_we_n;
        int ba = top->sd_ba, a = top->sd_a;
        if (cmd != 7) {
            if (first < 0) { first = t; if (t < 200000) err(t, "a command within 200 us"); }
            if (!top->sd_cke) err(t, "a command with CKE low");
        }
        switch (cmd) {
        case 3:
            if (!mode) err(t, "ACT before the mode");
            if (row[ba] >= 0) err(t, "ACT on an open bank");
            if (t - pre_t[ba] < tRP) err(t, "ACT before tRP");
            if (t - act_t[ba] < tRC) err(t, "ACT before tRC");
            if (t - ref_t < tRFC) err(t, "ACT before tRFC");
            if (t - any_act < tRRD) err(t, "ACT before tRRD");
            row[ba] = a; act_t[ba] = t; any_act = t; break;
        case 5: case 4: {
            if (row[ba] < 0) { err(t, "READ or WRITE on a closed bank"); break; }
            if (t - act_t[ba] < tRCD) err(t, "READ or WRITE before tRCD");
            if (a & 0x400) err(t, "auto-precharge: not expected");
            uint32_t w = ((uint32_t)ba << 22) | ((uint32_t)row[ba] << 9) | (a & 0x1ff);
            if (cmd == 5) { rd_edge = edge; rd_word = mem[w]; reads++; if (top->sd_dm) err(t, "READ with a byte masked"); }
            else {
                if (!top->sd_dq_oe) err(t, "WRITE without data");
                uint16_t d = top->sd_dq_o, m = mem[w];
                if (!(top->sd_dm & 1)) m = (m & 0xff00) | (d & 0xff);
                if (!(top->sd_dm & 2)) m = (m & 0x00ff) | (d & 0xff00);
                if ((top->sd_dm & 3) == 3) err(t, "WRITE with both bytes masked");
                mem[w] = m; wr_t[ba] = t; writes++;
            }
            break; }
        case 2:
            for (int b = 0; b < 4; b++) if ((a & 0x400) || b == ba) {
                if (row[b] >= 0 && t - act_t[b] < tRAS) err(t, "PRE before tRAS");
                if (row[b] >= 0 && t - wr_t[b] < tWR) err(t, "PRE before tWR");
                row[b] = -1; pre_t[b] = t;
            }
            break;
        case 1:
            for (int b = 0; b < 4; b++) { if (row[b] >= 0) err(t, "REF with a bank open"); if (t - pre_t[b] < tRP) err(t, "REF before tRP"); }
            if (t - ref_t < tRFC) err(t, "REF before tRFC");
            if (mode) { if (t - last_ref > max_gap) max_gap = t - last_ref; } else init_refs++;
            last_ref = t; ref_t = t; refs++; break;
        case 0:
            for (int b = 0; b < 4; b++) if (row[b] >= 0) err(t, "MRS with a bank open");
            if (init_refs < 2) err(t, "the mode before two refreshes");
            if ((a & 0x3ff) != 0x220) err(t, "mode: not CAS 2, bursts of 1, single writes");
            mode = true; last_ref = t; break;
        case 6: err(t, "burst stop"); break;
        }
        if (top->sd_dq_oe && cmd != 4) err(t, "data driven outside a WRITE");
    }
    // what the pins show after the part's edge `edge`, until the next
    uint16_t dq() { return (rd_edge >= 0 && edge == rd_edge + 1) ? rd_word : (uint16_t)(0xdead ^ edge); }
};

#endif
