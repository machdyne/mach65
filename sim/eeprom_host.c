/*
 * mach65 -- Bandai's serial EEPROMs in the model (model/nes_cart.h,
 * ee_*), driven as a game drives them through 800Dh: a page write of
 * every byte, then one sequential read of them all, on the 24C02
 * (mapper 16) and the X24C01 (mapper 159). sim/eeprom_tb.v does the
 * same to the gateware (rtl/nes/nes_eeprom.v).
 * Sources: EEPROM-DS, NESDEV-MAP.
 */
#include <stdio.h>
#include <string.h>
#include "../model/nes.c"

static nes_t N;
static void w(int scl, int sda, int rd) { ee_wr(&N, (uint8_t)(scl << 5 | sda << 6 | rd << 7)); }
static void start(void) { w(0,1,0); w(1,1,0); w(1,0,0); w(0,0,0); }
static void stop(void)  { w(0,0,0); w(1,0,0); w(1,1,0); w(0,1,0); }
static int send(int byte, int lsb) {
    for (int i = 0; i < 8; i++) { int b = lsb ? (byte >> i) & 1 : (byte >> (7 - i)) & 1; w(0,b,0); w(1,b,0); w(0,b,0); }
    w(0,1,1); w(1,1,1); int ack = !ee_line(&N); w(0,1,1); return ack;
}
static int recv(int lsb, int ack) {
    int v = 0;
    for (int i = 0; i < 8; i++) { w(0,1,1); w(1,1,1); int b = ee_line(&N); v = lsb ? v | b << i : v << 1 | b; w(0,1,1); }
    w(0,!ack,0); w(1,!ack,0); w(0,!ack,0); return v;
}
int main(void) {
    int fails = 0;
    for (int c01 = 0; c01 < 2; c01++) {
        int bad = 0, n = c01 ? 128 : 256, pg = c01 ? 4 : 8;
        memset(&N, 0, sizeof N); N.mapper = c01 ? 159 : 16; N.ee.out = N.ee.sda = 1;
        for (int a = 0; a < n; a += pg) {
            start(); int ok = 1;
            if (!c01) { ok &= send(0xa0, 0); ok &= send(a, 0); } else ok &= send(a, 1);      /* the X24C01: the address, then R/W in bit 7 */
            for (int i = 0; i < pg; i++) ok &= send(((a + i) * 7 + 3) & 255, c01);
            stop();
            if (!ok) { printf("%s: no acknowledge writing %d\n", c01 ? "X24C01" : "24C02", a); bad = 1; }
        }
        start();
        if (!c01) { send(0xa0, 0); send(0, 0); start(); send(0xa1, 0); } else send(0x80, 1);
        for (int a = 0; a < n; a++) {
            int v = recv(c01, a < n - 1);
            if (v != ((a * 7 + 3) & 255) && !bad) { printf("%s: byte %d read %02x\n", c01 ? "X24C01" : "24C02", a, v); bad = 1; }
        }
        stop();
        printf("eeprom %s: %s\n", c01 ? "X24C01" : "24C02", bad ? "FAILED" : "ok");
        fails += bad;
    }
    return fails != 0;
}
