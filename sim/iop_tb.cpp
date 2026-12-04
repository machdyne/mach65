// mach65 -- the whole NES system (boards/nes/nes_sys.v) from power-on
// to a game: the I/O processor's firmware finds the images on a card,
// the bench chooses one in the menu with the controller, the firmware
// loads it into the SDRAM and switches the machine on; from there the
// machine is compared with the model (model/nes.c) as nes_tb.cpp
// compares: every processor cycle's address, direction and byte, the
// sound sample after it, and every frame's picture.
//
//   iop_tb card.img image.nes [-n downs] [-f frames] [-m] [-a] [-u | -U] [-w out.img] [-S hexbytes]
//
// `image.nes` is the file the model gets; `downs` is how often the
// bench presses Down before Start, to reach it in the list. -m: after
// the frames, go back to the menu and start the same game again; the
// machine must start exactly as before (its memories aside, which the
// second run only reads after writing if the program is sane -- so
// the second comparison stops at the first frames).
//
// The card is a model of an SD card in SPI mode, the SDRAM the one of
// sdram_model.h with its timing rules.
// Sources: the SD Physical Layer Simplified Specification, chapter 7
// (the commands the firmware's sd.c uses, and their answers).
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <vector>
#include <deque>
// Built with -DA2600 (and Verilator's --prefix Vnes_sys), the same bench
// runs boards/a2600/a2600_sys.v against model/a2600.c instead.
#include "Vnes_sys.h"
#ifdef A2600
#define SYS a2600_sys
#else
#define SYS nes_sys
#endif
#ifdef DDR3
#ifdef A2600
#include "Vnes_sys_a2600_sys.h"
#else
#include "Vnes_sys_nes_sys.h"
#endif
#include "Vnes_sys_ddr3_m65.h"
#include "Vnes_sys_sh_ddr3mem.h"
#include "Vnes_sys_ddr3_phy_ecp5.h"
#endif
#include "sdram_model.h"
#include "usbdev.h"
#ifdef A2600
#include <deque>
#include "../model/a2600.h"
#else
#include "../model/nes.h"
#endif

static Vnes_sys *top;
static Sdram<Vnes_sys> sdram;

// ---- the card ----
struct Card {
    std::vector<uint8_t> img;
    std::deque<uint8_t> out;
    uint8_t cmd[6]; int ncmd = 0;
    int sck_p = 0, bits = 0; uint8_t sh_in = 0, sh_out = 0xff;
    bool idle = true, acmd = false; int tries = 0;
    long blocks = 0, errors = 0, wblocks = 0;
    int wstate = 0, wn = 0; uint32_t wlba = 0; uint8_t wbuf[514];    // a block being written: 1 waiting for its start token, 2 taking its bytes
    void command() {
        int c = cmd[0] & 0x3f;
        uint32_t arg = ((uint32_t)cmd[1] << 24) | (cmd[2] << 16) | (cmd[3] << 8) | cmd[4];
        out.push_back(0xff);                    // a byte's pause before the answer
        if (acmd && c == 41) { if (++tries >= 3) idle = false; out.push_back(idle ? 1 : 0); acmd = false; return; }
        acmd = false;
        switch (c) {
        case 0: idle = true; tries = 0; out.push_back(1); break;
        case 8: out.push_back(1); out.push_back(0); out.push_back(0); out.push_back(1); out.push_back(cmd[4]); break;
        case 55: acmd = true; out.push_back(idle ? 1 : 0); break;
        case 58: out.push_back(idle ? 1 : 0); out.push_back(0xc0); out.push_back(0xff); out.push_back(0x80); out.push_back(0); break;
        case 16: out.push_back(0); break;
        case 9: {
            static const uint8_t csd[16] = { 0x40, 0x0e, 0, 0x32, 0x5b, 0x59, 0, 0, 0x3f, 0xff, 0x7f, 0x80, 0x0a, 0x40, 0, 1 };
            out.push_back(0); out.push_back(0xff); out.push_back(0xfe);
            for (int i = 0; i < 16; i++) out.push_back(csd[i]);
            out.push_back(0); out.push_back(0); break; }
        case 17: {
            if (idle || (size_t)arg * 512 + 512 > img.size()) { out.push_back(idle ? 5 : 0x40); errors++; break; }
            out.push_back(0); out.push_back(0xff); out.push_back(0xff); out.push_back(0xfe);
            for (int i = 0; i < 512; i++) out.push_back(img[(size_t)arg * 512 + i]);
            out.push_back(0); out.push_back(0); blocks++; break; }
        case 24:
            if (idle || (size_t)arg * 512 + 512 > img.size()) { out.push_back(idle ? 5 : 0x40); errors++; break; }
            out.push_back(0); wstate = 1; wlba = arg; break;
        default: out.push_back(idle ? 5 : 4); break;    // illegal command
        }
    }
    // after each of our clocks: the pins
    void step() {
        int sck = top->sd_sck;
        if (top->sd_ss) { ncmd = 0; bits = 0; sck_p = sck; top->sd_miso = 1; if (wstate) { errors++; wstate = 0; } return; }
        if (sck && !sck_p) {                    // rising: the card takes a bit
            sh_in = (uint8_t)((sh_in << 1) | top->sd_mosi);
            if (++bits == 8) {
                bits = 0;
                if (wstate == 1 && !ncmd) { if (sh_in == 0xfe) { wstate = 2; wn = 0; } else if (sh_in != 0xff) { errors++; wstate = 0; } }
                else if (wstate == 2) {
                    wbuf[wn++] = sh_in;
                    if (wn == 514) {        // the block and its two check bytes: accepted, busy for a while, done
                        memcpy(&img[(size_t)wlba * 512], wbuf, 512); wblocks++; wstate = 0;
                        out.push_back(0x05); for (int i = 0; i < 6; i++) out.push_back(0x00);
                    }
                }
                else if (ncmd || (sh_in & 0xc0) == 0x40) { cmd[ncmd++] = sh_in; if (ncmd == 6) { ncmd = 0; command(); } }
            }
        }
        if (!sck && sck_p) {                    // falling: the card sets the next bit
            if (bits == 0) { if (out.empty()) sh_out = 0xff; else { sh_out = out.front(); out.pop_front(); } }
            else sh_out = (uint8_t)(sh_out << 1);
        }
        top->sd_miso = (sh_out >> 7) & 1;
        sck_p = sck;
    }
};
static Card card;

static long clk;
// the display, as a monitor would put it together from the syncs
static uint32_t scr[480][640];
static int sx, sy, hs_p = 1, vs_p = 1, de_p;
static void display()
{
    if (!top->vvs && vs_p) sy = -1;             // a new frame: lines count from the first with picture
    if (top->vde) {
        if (sy < 0) sy = 0;
        if (sx < 640 && sy < 480) scr[sy][sx] = (top->vr << 16) | (top->vg << 8) | top->vb;
        sx++;
    } else if (de_p) { sy++; sx = 0; }
    de_p = top->vde; hs_p = top->vhs; vs_p = top->vvs;
}
static void save_screen(const char *name)
{
    FILE *f = fopen(name, "wb"); if (!f) return;
    fprintf(f, "P6\n640 480\n255\n");
    for (int y = 0; y < 480; y++) for (int x = 0; x < 640; x++) { fputc(scr[y][x] >> 16, f); fputc(scr[y][x] >> 8, f); fputc(scr[y][x], f); }
    fclose(f);
}
// ---- USB: the board's 48 MHz, a third clock that knows nothing of the others, and what is plugged in ----
static UsbDev usbdev[2];
static bool use_usb, usb_swap;
static const char *board26;  // -b: the 2600's board, as a name on the card gives it
static int pad_setup;       // 1 (-P): set the pad up on the Controllers screen first; 2 (-Q): it was, on this card
static long t_u = 3333, t_now;
static void usb_clocks()
{
    while (t_u <= t_now) {
        // each line: the host if it drives, else a device if it does, else the device's pull-up, else nothing
        int dp = 0, dm = 0;
        for (int p = 0; p < 2; p++) {
            bool hdp, hdm; int d = usbdev[p].attached ? usbdev[p].drive() : -1;
            if ((top->usb_dp__en >> p) & 1) { hdp = (top->usb_dp__out >> p) & 1; hdm = (top->usb_dm__out >> p) & 1; }
            else if (d >= 0) { bool j = (d == UsbDev::J), k = (d == UsbDev::K); hdp = usbdev[p].ls ? k : j; hdm = usbdev[p].ls ? j : k; }
            else if (usbdev[p].attached) { hdp = !usbdev[p].ls; hdm = usbdev[p].ls; }
            else { hdp = hdm = false; }
            if (((top->usb_dp__en >> p) & 1) && d >= 0) {
                // both drive: allowed only while they say the same (the end of one's EOP, the idle before the other's SYNC)
                int hl = usbdev[p].line_of(hdp, hdm);
                if (hl != d) usbdev[p].errors++, usbdev[p].why[0]++; else usbdev[p].overlap++;
            }
            dp |= hdp << p; dm |= hdm << p;
            usbdev[p].step(hdp, hdm);
        }
        top->usb_dp = dp; top->usb_dm = dm;
        top->clk48 = 1; top->eval(); top->clk48 = 0; top->eval(); t_u += 20833;
    }
}

#ifdef DDR3
// Two clocks that know nothing of each other: the pixel clock (39.692
// ns) and the DDR3's system clock (20.833 ns), which starts at a
// moment the bench is given (-p picoseconds). Their edges slide past
// each other all the time: every phase comes up.
static long t_p = 0, t_d = 7777;
static unsigned held0; static bool held_set;
static bool was_own; static unsigned c_last, h_last, held_ctl; static long c_cyc, c_refs; static unsigned max_own;
static void tick()
{
    t_now = t_p; usb_clocks();
    while (t_d <= t_p) {
        top->d_clk = 1; top->eval(); top->d_clk = 0; top->eval(); t_d += 20833;
        // The count of refreshes owed is the engine's to keep (sh_ddr3mem.v). Zeitlos's controller, which
        // has the memory before a game and in the menu, counts its 7.8 us from each refresh it issues,
        // after whatever it was doing: its average is measured here, not judged.
        auto *ph = top->SYS->ddr__DOT__ddr3->phy;
        bool own = top->SYS->__PVT__ddr__DOT__eng_own;
        if (own && !was_own) ph->ref_debt = 0;
        if (!own) {
            held_ctl += ph->ref_held - h_last;
            if (card.blocks) { c_cyc++; c_refs += ph->refreshes - c_last; }      // (the training, before the card, holds them back on purpose)
        }
        else if (ph->ref_debt > max_own) max_own = ph->ref_debt;
        was_own = own;
        c_last = ph->refreshes; h_last = ph->ref_held;
    }
    top->pclk = 1; top->eval();
    card.step();
    top->pclk = 0; top->eval();
    display();
    clk++; t_p += 39692;
}
#else
static void tick()
{
    t_now += 39692; usb_clocks();
    top->sd_dq_i = sdram.dq();
    top->pclk = 1; top->eval();
    sdram.step(top); card.step();
    top->sd_dq_i = sdram.dq_fall();
    top->pclk = 0; top->eval();
    display();
    clk++;
}
#endif

#ifdef DDR3
#define WAIT_MS 900
#else
#define WAIT_MS 400
#endif
#ifdef A2600
static uint8_t wram0[64]; static int nwram0;     // (-S: the NES's)
static a2600_t n;
struct Bus { uint16_t a; uint8_t w, v; uint16_t snd; };
static std::deque<Bus> tr;
static std::deque<uint16_t> mpx;
static int m_frames;
static void trace(uint16_t a, int wr, uint8_t v) { tr.push_back({ a, (uint8_t)wr, v, (uint16_t)(n.tia.level * 1984) }); }
static void clock_out(void *, uint16_t pix, int hc, int fl) { mpx.push_back(pix); if (hc == 0 && fl == 0) m_frames++; (void)hc; }
static std::vector<uint8_t> rom26;
// a cycle of the model, with the controllers as the machine has them now (from the
// I/O processor: with -u, a key let go reaches the machine some milliseconds after it starts)
static void step26() { n.pad[0] = top->dbg_pad1; n.pad[1] = top->dbg_pad2; a2600_run_cycle(&n); }
static void start_model(const uint8_t *img, long sz)
{
    rom26.assign(img, img + sz);
    memset(&n, 0, sizeof n);
    n.trace = trace; n.clock_out = clock_out;
    tr.clear(); mpx.clear(); m_frames = 0;
    // one start only: the reset's own bus cycles go into the trace
    int sc = 0, b = -1;
    if (board26) { char t[16]; snprintf(t, sizeof t, "[%s]", board26); b = a26_board_tag(t, &sc); }
    if (b >= 0) a2600_init_as(&n, rom26.data(), (uint32_t)sz, b, sc);
    else a2600_init(&n, rom26.data(), (uint32_t)sz);
    if (pad_setup == 1 || pad_setup == 2) { n.sw_bw = 1; n.sw_diff[0] = 1; }    // as -P sets them on the Controllers screen
}
// the second start: the machine's state is the power-on one again, but the
// display's lines run on, so only the reset sequence's addresses are compared
static int restart(const uint8_t *img, long sz)
{
    start_model(img, sz);
    for (size_t ti = 0; ti < 8; ) {
        bool ce = top->dbg_ce; uint16_t a = top->dbg_addr; bool rw = top->dbg_rw;
        tick();
        if (!ce) continue;
        while (tr.empty()) step26();
        Bus m = tr.front(); tr.pop_front();
        if (a != m.a || (uint8_t)!rw != m.w) { printf("second start, cycle %zu: gateware %04x, model %04x\n", ti, a, m.a); return 1; }
        ti++;
    }
    for (long i = 0; i < 25200L * 100; i++) tick();
    if (!top->running) { printf("the machine stopped\n"); return 1; }
    printf("  the second start: the reset sequence as the first\n");
    return 0;
}
// every bus cycle, every colour clock's pixel and the sound, against the model, for `frames` of the game's frames
static int run(const uint8_t *img, long sz, int frames, bool)
{
    start_model(img, sz);
    long cyc = 0, clocks = 0; uint16_t last_snd = 0, snd_p = top->snd;
    while (m_frames <= frames) {
        tick();         // (as a2600_tb.cpp, the machine's strobes are looked at after the edge)
        bool ce = top->dbg_ce;
        uint16_t a = top->dbg_addr; bool rw = top->dbg_rw; uint8_t v = rw ? top->dbg_din : top->dbg_dout;
        bool ps = top->pix_stb; uint16_t px = top->pix;
        if (!top->running) { printf("cycle %ld: the machine was switched off\n", cyc); return 1; }
        if (ps) {
            while (mpx.empty()) step26();
            uint16_t want = mpx.front(); mpx.pop_front();
            if (getenv("A26DBG") && clocks < 12) printf("px %ld: gw %03x x %d model %03x\n", clocks, px, top->pix_x, want);
            if (px != want && !getenv("A26DBG")) { printf("colour clock %ld (frame %d, line %d): gateware pixel %03x, model %03x\n", clocks, m_frames, n.tia.fline, px, want); return 1; }
            clocks++;
        }
        if (ce) {
            while (tr.empty()) step26();
            Bus m = tr.front(); tr.pop_front();
            last_snd = m.snd;
            if (a != m.a || (uint8_t)!rw != m.w || v != m.v) {
                printf("cycle %ld (frame %d): gateware %04x %c %02x, model %04x %c %02x\n", cyc, m_frames, a, rw ? 'r' : 'w', v, m.a, m.w ? 'w' : 'r', m.v);
                return 1;
            }
            cyc++;
        }
        if (top->snd != snd_p) {
            if (top->snd != last_snd) { printf("cycle %ld (frame %d): sound, gateware %u, model %u\n", cyc, m_frames, top->snd, last_snd); return 1; }
            snd_p = top->snd;
        }
    }
    printf("  %d frames, %ld processor cycles, %ld colour clocks: the machine from the card and the model agree\n", frames, cyc, clocks);
    return 0;
}

#else
static nes_t n;
static uint8_t wram0[64]; static int nwram0;
struct Bus { uint16_t a; uint8_t w, v; uint16_t snd; };
static std::vector<Bus> tr;
static void trace(uint16_t a, int wr, uint8_t v) { tr.push_back({ a, (uint8_t)wr, v, n.apu.out }); }

// one run of the machine against the model, from the moment it is switched on
// The second start of a machine: its memory is no longer empty, so only
// what does not depend on memory is compared: the reset sequence's
// addresses, to the first instruction's.
static int restart(const uint8_t *img, long sz)
{
    if (nes_load(&n, img, sz)) return 1;
    n.has_wram = 1; n.trace = trace; tr.clear();
    nes_reset(&n);
    nes_run_frame(&n);
    for (size_t ti = 0; ti < 8; ) {
        bool ce = top->dbg_ce; uint16_t a = top->dbg_addr; bool rw = top->dbg_rw;
        tick();
        if (!ce) continue;
        if (a != tr[ti].a || (uint8_t)!rw != tr[ti].w) { printf("second start, cycle %zu: gateware %04x, model %04x\n", ti, a, tr[ti].a); return 1; }
        ti++;
    }
    for (long i = 0; i < 25200L * 100; i++) tick();
    if (!top->running) { printf("the machine stopped\n"); return 1; }
    printf("  the second start: the reset sequence as the first\n");
    return 0;
}
static int run(const uint8_t *img, long sz, int frames, bool full)
{
    static uint16_t fb[240][256];
    if (nes_load(&n, img, sz)) { printf("the model does not take this image\n"); return 1; }
    n.has_wram = 1; n.trace = trace; tr.clear();
    memcpy(n.wram, wram0, nwram0);
    nes_reset(&n);
    size_t ti = 0; long cyc = 0; int dotc = 0;
    memset(fb, 0, sizeof fb);
    for (int fr = 0; fr < frames; fr++) {
        nes_run_frame(&n);
        long dots = 0;
        while (dots < (long)n.frame_dots) {
            bool ce = top->dbg_ce;
            uint16_t a = top->dbg_addr; bool rw = top->dbg_rw; uint8_t v = rw ? top->dbg_din : top->dbg_dout;
            bool dot = top->dot_tick;
            tick();
            if (ce) {
                if (ti >= tr.size()) { printf("cycle %ld: the gateware runs on beyond the model\n", cyc); return 1; }
                Bus m = tr[ti++];
                if (a != m.a || (uint8_t)!rw != m.w || v != m.v) {
                    printf("cycle %ld (frame %d): gateware %04x %c %02x, model %04x %c %02x (controllers %02x %02x)\n", cyc, fr, a, rw ? 'r' : 'w', v, m.a, m.w ? 'w' : 'r', m.v, top->dbg_pad1, top->dbg_pad2);
                    return 1;
                }
                if (top->snd != m.snd) { printf("cycle %ld (frame %d): sound, gateware %04x, model %04x\n", cyc, fr, top->snd, m.snd); return 1; }
                cyc++;
            }
            if (top->pix_stb) fb[top->pix_y][top->pix_x] = top->pix;
            if (dot) dots++;
            (void)dotc;
        }
        if (full || fr > 2) {
            long diff = 0;
            for (int y = 0; y < 240; y++) for (int x = 0; x < 256; x++) if (fb[y][x] != n.frame[y][x]) diff++;
            // the picture's last dot leaves the picture unit a clock or two after the frame's last dot is counted
            if (diff > 1) { printf("frame %d: %ld dots of the picture differ\n", fr, diff); return 1; }
        }
        tr.erase(tr.begin(), tr.begin() + ti); ti = 0;
    }
    printf("  %d frames, %ld processor cycles: the machine from the card and the model agree\n", frames, cyc);
    return 0;
}

#endif
// the first controller's buttons held for a while: by the pad input, or (-u) by the USB keyboard's keys
static void kbd_keys(int bits, bool esc)
{
    static const struct { int bit; uint8_t key; } map[] = {
        { 0x01, 0x1b }, { 0x02, 0x1d }, { 0x04, 0x2b }, { 0x08, 0x28 }, { 0x10, 0x52 }, { 0x20, 0x51 }, { 0x40, 0x50 }, { 0x80, 0x4f } };
    std::vector<uint8_t> r(8, 0); int k = 2;
    for (auto &m : map) if ((bits & m.bit) && k < 8) r[k++] = m.key;
    if (esc && k < 8) r[k++] = 0x29;
    usbdev[0].set_report(r);
}
static void pad(int bits, int ms)
{
    if (use_usb) kbd_keys(bits, false); else top->pad1 = bits;
    // (a small image is in main memory before the key is let go: the
    // comparison starts at the clock the machine is switched on)
    bool r0 = top->running;
    for (long i = 0; i < 25200L * ms && (r0 || !top->running); i++) tick();
    if (use_usb) kbd_keys(0, false); else top->pad1 = 0;
}
static void menu_key(int ms)
{
    if (use_usb) kbd_keys(0, true); else top->menu_key = 1;
    for (long i = 0; i < 25200L * ms; i++) tick();
    if (use_usb) kbd_keys(0, false); else top->menu_key = 0;
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    if (argc < 3) { fprintf(stderr, "iop_tb card.img image.nes [-n downs] [-f frames] [-m]\n"); return 2; }
    int downs = 0, frames = 60; bool again = false, alone = false; const char *shot = 0, *wout = 0;
    for (int i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-n") && i + 1 < argc) downs = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-f") && i + 1 < argc) frames = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-m")) again = true;
#ifdef DDR3
        else if (!strcmp(argv[i], "-p") && i + 1 < argc) t_d = atol(argv[++i]);
#endif
        else if (!strcmp(argv[i], "-w") && i + 1 < argc) wout = argv[++i];     // the card as it is at the end, to a file
        else if (!strcmp(argv[i], "-S") && i + 1 < argc) {                      // the model's memory at 6000h starts with these bytes (hex)
            const char *h = argv[++i];
            for (int k = 0; h[2 * k] && h[2 * k + 1] && k < 64; k++) { char b[3] = { h[2 * k], h[2 * k + 1], 0 }; wram0[k] = (uint8_t)strtol(b, 0, 16); nwram0 = k + 1; }
        }
        else if (!strcmp(argv[i], "-u")) use_usb = true;    // a low-speed USB keyboard in port 1 works the menu, and a full-speed pad is in port 2
        else if (!strcmp(argv[i], "-U")) { use_usb = true; usb_swap = true; }   // the other way round
        else if (!strcmp(argv[i], "-P")) { use_usb = true; pad_setup = 1; }   // (with the USB devices) set the pad up first; then the game sees its new buttons
        else if (!strcmp(argv[i], "-Q")) { use_usb = true; pad_setup = 2; }   // the pad was set up on this card: the game sees the new buttons from the start
        else if (!strcmp(argv[i], "-R")) { use_usb = true; pad_setup = 3; }   // it was, and Select on the Controllers screen puts it back as made
        else if (!strcmp(argv[i], "-b") && i + 1 < argc) board26 = argv[++i];  // (the 2600) the image's board is named on the card: "E0" ...
        else if (!strcmp(argv[i], "-a")) alone = true;      // no key is touched: the first image has to start by itself
        else if (!strcmp(argv[i], "-o") && i + 1 < argc) shot = argv[++i];     // the menu's picture, and the game's last
    }
    FILE *f = fopen(argv[1], "rb"); if (!f) { perror(argv[1]); return 2; }
    fseek(f, 0, SEEK_END); long csz = ftell(f); fseek(f, 0, SEEK_SET);
    card.img.resize(csz); if (fread(card.img.data(), 1, csz, f) != (size_t)csz) return 2; fclose(f);
    f = fopen(argv[2], "rb"); if (!f) { perror(argv[2]); return 2; }
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    std::vector<uint8_t> img(sz); if (fread(img.data(), 1, sz, f) != (size_t)sz) return 2; fclose(f);

    top = new Vnes_sys;
    top->bclk = 0; top->locked = 0; top->pclk = 0; top->pad1 = 0; top->pad2 = 0; top->reset_key = 0; top->menu_key = 0; top->sd_miso = 1;
#ifdef DDR3
    top->d_clk = 0; top->d_rst = 1; top->d_eclk = 0; top->d_ddrdel = 0; top->d_pause = 0; top->d_phy_rst = 0; top->d_phy_ready = 1; top->d_pll_locked = 1;
#endif
    top->clk48 = 0; top->usb_dp = 0; top->usb_dm = 0;
    if (UsbDev::crc5(0) != 0x02) { printf("the bench's CRC5 is wrong\n"); return 2; }
    { static const uint8_t gd[8] = { 0x80, 0x06, 0x00, 0x01, 0x00, 0x00, 0x40, 0x00 };      // a captured packet's: DD 94
      if (UsbDev::crc16(gd, 8) != 0x94dd) { printf("the bench's CRC16 is wrong\n"); return 2; } }
    usbdev[0].make(UsbDev::KEYBOARD, !usb_swap); usbdev[1].make(UsbDev::PAD, usb_swap);
    for (int i = 0; i < 4; i++) tick();
#ifdef DDR3
    top->d_rst = 0;
#endif
    top->locked = 1;

    int bad = 0;
    for (int round = 0; round < (again ? 2 : 1) && !bad; round++) {
        // the menu: wait for it, go down the list, press Start; if the
        // machine does not come on, look again
        long t0 = clk; int tries = 0;
        if (use_usb && round == 0) {
            usbdev[0].attached = usbdev[1].attached = true;
            // the keyboard is ready when it has been configured and told SET_IDLE; the pad when its report descriptor was read
            for (long i = 0; i < 25200L * 4000 && !(usbdev[0].idle_set && usbdev[0].configured && usbdev[1].rdesc_read && usbdev[1].configured); i++) tick();
            printf("usb: keyboard %s, pad %s, %.0f ms after power-on\n", usbdev[0].configured ? "configured" : "NOT configured", usbdev[1].rdesc_read ? "read" : "NOT read", clk / 25200.0);
            if (!(usbdev[0].configured && usbdev[1].rdesc_read)) { bad = 1; break; }
            for (long i = 0; i < 25200L * 50; i++) tick();
            if (pad_setup == 1 || pad_setup == 3) {
                // the menu, then the Controllers row after the images (Right pages down, and stops there), A: the screen; A: set up pad 1
                for (long i = 0; i < 25200L * WAIT_MS && !top->show_text; i++) tick();
                for (long i = 0; i < 25200L * 800; i++) tick();
                for (int d = 0; d < 12; d++) { pad(0x80, 30); pad(0, 30); }
                auto shot_at = [&](const char *what) { if (getenv("PADDBG")) { char nm[100]; snprintf(nm, sizeof nm, "build/padset-%s.ppm", what); save_screen(nm); printf("  (%s at %.0f ms)\n", nm, clk / 25200.0); } };
                shot_at("list");
                pad(0x01, 30); for (long i = 0; i < 25200L * 300; i++) tick();
                shot_at("screen");
                if (pad_setup == 3) {
                    long w0 = card.wblocks;
                    pad(0x04, 30);          // Select (Tab): as made
                    for (long i = 0; i < 25200L * 2000 && card.wblocks == w0; i++) tick();
                    for (long i = 0; i < 25200L * 300; i++) tick();
                    shot_at("as-made");
                    printf("pad as made: %ld block(s) written to the card\n", card.wblocks - w0);
                    if (card.wblocks == w0) { printf("putting the pad back as made was not written\n"); bad = 1; }
                    menu_key(60);
                    for (long i = 0; i < 25200L * 300; i++) tick();
                } else {
                pad(0x01, 30); for (long i = 0; i < 25200L * 300; i++) tick();
                shot_at("first");
                // the controls in the NES's order: Up (stick), Down (hat), Left (stick), Right (hat), A (button 5), B (6), Select (7), Start (1)
                static const uint8_t press[8][5] = {
                    { 0x80, 0x00, 0x0f, 0x00, 0 }, { 0x80, 0x80, 0x04, 0x00, 0 }, { 0x00, 0x80, 0x0f, 0x00, 0 }, { 0x80, 0x80, 0x02, 0x00, 0 },
                    { 0x80, 0x80, 0x0f, 0x10, 0 }, { 0x80, 0x80, 0x0f, 0x20, 0 }, { 0x80, 0x80, 0x0f, 0x40, 0 }, { 0x80, 0x80, 0x0f, 0x01, 0 } };
                const std::vector<uint8_t> rest = { 0x80, 0x80, 0x0f, 0x00, 0x00 };
#ifdef A2600
                const int nctl = 7;     // Up, Down, Left, Right, Fire, Game Reset, Game Select: the same presses, but B's
                static const int which[7] = { 0, 1, 2, 3, 4, 7, 6 };
#else
                const int nctl = 8;
                static const int which[8] = { 0, 1, 2, 3, 4, 5, 6, 7 };
#endif
                for (int c = 0; c < nctl; c++) {
                    usbdev[1].set_report(std::vector<uint8_t>(press[which[c]], press[which[c]] + 5));
                    for (long i = 0; i < 25200L * 120; i++) tick();
                    usbdev[1].set_report(rest);
                    for (long i = 0; i < 25200L * 150; i++) tick();
                }
                shot_at("mapped");
                // kept with its own A (button 5); then Esc, back to the list
                long w0 = card.wblocks;
                usbdev[1].set_report({ 0x80, 0x80, 0x0f, 0x10, 0 });
                for (long i = 0; i < 25200L * 150; i++) tick();
                usbdev[1].set_report(rest);
                for (long i = 0; i < 25200L * 2000 && card.wblocks == w0; i++) tick();
                for (long i = 0; i < 25200L * 300; i++) tick();
#ifdef A2600
                // the console's switches: down past pad 2 to Colour (B/W), and Left difficulty (A)
                pad(0x20, 30); pad(0, 30); pad(0x20, 30); pad(0, 30);
                pad(0x01, 30); for (long i = 0; i < 25200L * 600; i++) tick();
                pad(0x20, 30); pad(0, 30);
                pad(0x01, 30); for (long i = 0; i < 25200L * 600; i++) tick();
#endif
                shot_at("kept");
                printf("pad setup: %ld block(s) written to the card, %.0f ms after power-on\n", card.wblocks - w0, clk / 25200.0);
                if (card.wblocks == w0) { printf("the pad's settings were not written\n"); bad = 1; }
                menu_key(60);
                for (long i = 0; i < 25200L * 300; i++) tick();
                }
            }
        }
        if (alone) { for (long i = 0; i < 25200L * 20000 && !top->running; i++) tick(); tries = 6; }
        while (!top->running && tries < 6) {
            for (long i = 0; i < 25200L * WAIT_MS && !top->running; i++) tick();    // for the card and the list (and, with DDR3, the training before them)
            if (top->running) break;
            // (the second time round: Select first, which reads the card again and starts the list from its top)
            if (round == 1 && tries == 0) { long b0 = card.blocks; pad(0x04, 30); for (long i = 0; i < 25200L * 600; i++) tick(); if (card.blocks == b0) { printf("Select did not read the card again\n"); bad = 1; } }
            for (int d = 0; d < downs; d++) { pad(0x20, 30); pad(0, 30); }
            if (shot && round == 0 && tries == 0) { for (long i = 0; i < 25200L * 40; i++) tick(); char nm[300]; snprintf(nm, sizeof nm, "%s-menu.ppm", shot); save_screen(nm); }
            pad(0x08, 30);
            for (long i = 0; i < 25200L * 1500 && !top->running; i++) tick();       // loading
            tries++;
        }
        if (!top->running) { printf("the machine was never switched on (%ld blocks read from the card)\n", card.blocks); bad = 1; break; }
#ifdef DDR3
        if (!held_set) {    // from the first start on, no refresh may be late any more
            held_set = true; held0 = top->SYS->ddr__DOT__ddr3->phy->ref_held; top->SYS->ddr__DOT__ddr3->phy->max_ref_gap = 0; top->SYS->ddr__DOT__ddr3->phy->max_debt = 0;
        }
#endif
        if (top->show_text) { printf("the machine runs behind the menu's text\n"); bad = 1; }
        printf("round %d: switched on %.0f ms after %s, %ld blocks read from the card\n", round + 1, (clk - t0) / 25200.0, round ? "the menu key" : "power-on", card.blocks);
        bad |= round ? restart(img.data(), sz) : run(img.data(), sz, frames, true);
        if (shot && round == 0) { char nm[300]; snprintf(nm, sizeof nm, "%s-game.ppm", shot); save_screen(nm); }
        if (again && round == 0) {
            menu_key(use_usb ? 60 : 20);
            if (top->running || !top->show_text) { printf("the menu key did not bring the menu back\n"); bad = 1; }
            for (long i = 0; i < 25200L * 100; i++) tick();
        }
    }
    if (use_usb && !bad) {
        // the pad: left on the stick, button 2 (A) and button 10 (Start); then down on the hat and button 3 (B); then nothing
        struct T { std::vector<uint8_t> r; int want; const char *what; };
        std::vector<T> t = {
            { { 0x00, 0x80, 0x0f, 0x02, 0x02 }, 0x40 | 0x01 | 0x08, "left, A, Start" },
            { { 0x80, 0x80, 0x04, 0x04, 0x00 }, 0x20 | 0x02, "down (hat), B" },
            { { 0x80, 0xff, 0x0f, 0x00, 0x01 }, 0x20 | 0x04, "down (stick), Select" },
            { { 0x80, 0x80, 0x0f, 0x00, 0x00 }, 0, "nothing" } };
        if (pad_setup == 1 || pad_setup == 2)      // as set up: Up stick, Down hat, Left stick, Right hat, A 5, B 6 (the 2600: none), Select 7, Start 1
            t = {
                { { 0x80, 0x00, 0x0f, 0x10, 0x00 }, 0x10 | 0x01, "up (stick), button 5: up, A" },
                { { 0x80, 0x80, 0x04, 0x02, 0x00 }, 0x20, "down (hat), button 2: down only" },
                { { 0x00, 0x80, 0x0f, 0x00, 0x01 }, 0x40, "left (stick), button 9: left only" },
                { { 0x80, 0x80, 0x02, 0x41, 0x00 }, 0x80 | 0x08 | 0x04, "right (hat), buttons 1, 7: right, Start, Select" },
#ifdef A2600
                { { 0x80, 0x80, 0x0f, 0x20, 0x00 }, 0, "button 6: nothing (Fire is button 5 only)" },
#else
                { { 0x80, 0x80, 0x0f, 0x20, 0x00 }, 0x02, "button 6: B" },
#endif
                { { 0xff, 0x80, 0x0f, 0x00, 0x00 }, 0, "right (stick): nothing" },
                { { 0x80, 0x80, 0x0f, 0x00, 0x00 }, 0, "nothing" } };
        for (auto &c : t) {
            usbdev[1].set_report(c.r);
            for (long i = 0; i < 25200L * 40; i++) tick();
            if (top->dbg_pad1 != c.want) { printf("usb pad: %s gave %02x, not %02x\n", c.what, top->dbg_pad1, c.want); bad = 1; }
        }
        // the keyboard, to the machine: X and the right arrow, with Shift
        { std::vector<uint8_t> r = { 0x02, 0, 0x1b, 0x4f, 0, 0, 0, 0 }; usbdev[0].set_report(r); }
        for (long i = 0; i < 25200L * 60; i++) tick();
        if (top->dbg_pad1 != (0x01 | 0x80 | 0x04)) { printf("usb keyboard: X, right, Shift gave %02x\n", top->dbg_pad1); bad = 1; }
        kbd_keys(0, false);
        for (long i = 0; i < 25200L * 60; i++) tick();
        if (top->dbg_pad1 != 0 || top->dbg_pad2 != 0) { printf("usb: keys let go, and the machine still sees %02x %02x\n", top->dbg_pad1, top->dbg_pad2); bad = 1; }
        for (int p = 0; p < 2; p++) {
            printf("  usb port %d (%s, %s speed): %ld bus reset(s), %ld SETUPs, %ld INs, %ld reports taken, %ld request(s) refused, %ld clock(s) of both driving the same, %ld error(s)\n", p + 1,
                   usbdev[p].kind == UsbDev::KEYBOARD ? "keyboard" : "pad", usbdev[p].ls ? "low" : "full",
                   usbdev[p].resets, usbdev[p].setups, usbdev[p].ins, usbdev[p].reports_sent, usbdev[p].stalls, usbdev[p].overlap, usbdev[p].errors);
            if (usbdev[p].errors) { printf("    errors by place:"); for (int w = 0; w < 16; w++) printf(" %ld", usbdev[p].why[w]); printf("\n"); }
            if (usbdev[p].errors || !usbdev[p].reports_sent) bad = 1;
        }
    }
    if (wout) {
        // a little longer, for a save on the way back to the menu to finish
        for (long i = 0; i < 25200L * 300; i++) tick();
        FILE *o = fopen(wout, "wb"); if (o) { fwrite(card.img.data(), 1, card.img.size(), o); fclose(o); }
        printf("  %ld blocks written to the card\n", card.wblocks);
    }
#ifdef DDR3
    {
        auto *ph = top->SYS->ddr__DOT__ddr3->phy;
        unsigned errs = ph->errors, rd = ph->reads, wr = ph->writes, rf = ph->refreshes, gap = ph->max_ref_gap, rg = ph->min_rd_gap;
        unsigned held = ph->ref_held - held_ctl;     // nine owed while the engine had the memory
        int late = (top->SYS->ddr__DOT__mem->late_c ? 1 : 0) | (top->SYS->ddr__DOT__mem->late_p ? 2 : 0);
        printf("  card: %ld block reads, %ld refused; DDR3: %u writes, %u reads (closest two %u cycles apart), %u refreshes (longest gap %.1f us), %u rule(s) broken, late marks %d; refreshes owed with the engine: %u at the most, nine %u time(s); Zeitlos's controller refreshed every %.2f us on average\n",
               card.blocks, card.errors, wr, rd, rg, rf, gap * 0.020833, errs, late, max_own, held, c_refs ? c_cyc * 0.020833 / c_refs : 0.0);
        unsigned wpf = top->SYS->ddr__DOT__mem->worst_pf, wps = top->SYS->ddr__DOT__mem->worst_ps, wc = top->SYS->ddr__DOT__mem->worst_c;
        printf("  the longest a block took, in 48 MHz cycles: the processor's %u after its tick was seen (the next comes at 26), the picture unit's %u after it was asked for while fetching (40 is late), %u while not (52)\n", wc + 1, wpf + 1, wps + 1);
        if (card.errors || errs || late || !rd || held || max_own > 6 || gap > 3370) bad = 1;
    }
#else
    printf("  card: %ld block reads, %ld refused; SDRAM: %ld writes, %ld reads, %ld refreshes (longest gap %.1f us), %ld rule(s) broken\n",
           card.blocks, card.errors, sdram.writes, sdram.reads, sdram.refs, sdram.max_ref_gap * 0.0397, sdram.errors);
    if (card.errors || sdram.errors || sdram.max_ref_gap > 394) bad = 1;
#endif
    printf(bad ? "iop: FAILED\n" : "iop: passed\n");
    return bad;
}
