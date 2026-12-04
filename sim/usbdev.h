// mach65 -- for the benches: USB devices at the wire. A device watches
// D+ and D- of one host port a 48 MHz clock at a time and answers as a
// real one would: a low-speed boot keyboard, or a full-speed game pad
// with a report descriptor.
//
// Written from the specification, not from the host controller's code
// (which is Zeitlos's) nor from Zeitlos's own device model, so that
// the two sides check each other: NRZI, bit stuffing, SYNC and EOP
// (USB 2.0 chapter 7); packets, both CRCs, the transactions and the
// data toggles (chapter 8); the standard requests and descriptors
// (chapter 9); the HID class's descriptors and requests.
//
// A bit is 4 clocks at full speed and 32 at low speed. A low-speed
// device pulls D- up, so its idle (J) is D- high: every line state is
// the other way round from full speed. No hub (no PRE).
//
// What it checks of the host and counts as errors: CRCs, stuffing,
// PIDs with their complements, the toggle of SETUP's data, an OUT
// where none is expected.
//
// Sources: USB20 (chapters 7, 8, 9); USB-HID (Device Class Definition
// for HID 1.11: the HID descriptor, GET_DESCRIPTOR(report), SET_IDLE,
// SET_PROTOCOL, the boot keyboard's report; the usage tables).
#ifndef M65_USBDEV_H
#define M65_USBDEV_H
#include <cstdint>
#include <cstdio>
#include <vector>
#include <deque>

struct UsbDev {
    enum { SE0 = 0, J = 1, K = 2 };
    enum { KEYBOARD, PAD };
    int kind = KEYBOARD;
    bool ls = true;             // low speed
    bool attached = false;
    int T = 32;                 // clocks a bit
    // counters for the bench
    long why[16] = {0}; long overlap = 0; long errors = 0, resets = 0, setups = 0, ins = 0, reports_sent = 0, stalls = 0;
    bool configured = false, protocol_set = false, idle_set = false, rdesc_read = false;
    int address = 0;

    // ---- what the device is ----
    std::vector<uint8_t> dev_desc, cfg_desc, rep_desc;
    std::vector<uint8_t> report;        // what the interrupt endpoint has to say
    bool report_new = false;
    bool always_report = false;         // answer every IN (a device that was never told SET_IDLE(0))

    void make(int k, bool lowspeed)
    {
        kind = k; ls = lowspeed; T = ls ? 32 : 4;
        if (kind == KEYBOARD) {
            dev_desc = { 18, 1, 0x10, 0x01, 0, 0, 0, 8, 0x34, 0x12, 0x01, 0x00, 0x00, 0x01, 0, 0, 0, 1 };
            rep_desc = { 0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01,
                         0x75, 0x01, 0x95, 0x08, 0x81, 0x02, 0x95, 0x01, 0x75, 0x08, 0x81, 0x01, 0x95, 0x06, 0x75, 0x08,
                         0x15, 0x00, 0x25, 0x65, 0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x81, 0x00, 0xC0 };
            cfg_desc = { 9, 2, 34, 0, 1, 1, 0, 0xA0, 50,
                         9, 4, 0, 0, 1, 3, 1, 1, 0,                       // HID, boot, keyboard
                         9, 0x21, 0x11, 0x01, 0, 1, 0x22, (uint8_t)rep_desc.size(), 0,
                         7, 5, 0x81, 3, 8, 0, 10 };
            report.assign(8, 0);
        } else {
            dev_desc = { 18, 1, 0x10, 0x01, 0, 0, 0, 8, 0x35, 0x12, 0x02, 0x00, 0x00, 0x01, 0, 0, 0, 1 };
            // a joystick: X, Y (0 to 255), a hat (0 to 7, anything else: the middle), four bits of
            // nothing, ten buttons, six bits of nothing: five bytes
            rep_desc = { 0x05, 0x01, 0x09, 0x04, 0xA1, 0x01,
                         0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x02, 0x09, 0x30, 0x09, 0x31, 0x81, 0x02,
                         0x25, 0x07, 0x75, 0x04, 0x95, 0x01, 0x09, 0x39, 0x81, 0x42,
                         0x75, 0x04, 0x95, 0x01, 0x81, 0x01,
                         0x05, 0x09, 0x19, 0x01, 0x29, 0x0A, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x0A, 0x81, 0x02,
                         0x75, 0x06, 0x95, 0x01, 0x81, 0x01, 0xC0 };
            cfg_desc = { 9, 2, 34, 0, 1, 1, 0, 0x80, 50,
                         9, 4, 0, 0, 1, 3, 0, 0, 0,                       // HID, no boot protocol
                         9, 0x21, 0x11, 0x01, 0, 1, 0x22, (uint8_t)rep_desc.size(), 0,
                         7, 5, 0x81, 3, 8, 0, 4 };
            report = { 0x80, 0x80, 0x0f, 0x00, 0x00 };
        }
    }
    void set_report(const std::vector<uint8_t> &r) { if (r != report) { report = r; report_new = true; } }

    // ---- the wire ----
    int line_of(bool dp, bool dm) const
    {
        if (!dp && !dm) return SE0;
        if (dp && dm) return SE0;       // never, on a sane bus
        return (dp != ls) ? J : K;      // full speed: J is D+ high; low speed: D- high
    }
    // what this device puts on the wire this clock: -1 nothing (the pull-up holds J if attached)
    std::deque<uint8_t> tx;             // line states, a bit each
    int tx_sub = 0, tx_wait = 0;
    int drive() const { return (!tx.empty() && tx_wait == 0) ? tx.front() : -1; }

    // receiver
    int last_line = J, phase = 0, se0_run = 0;
    bool in_packet = false;
    int prev_level = J, ones = 0, nbits = 0, sync_seen = 0;
    bool stuff_err = false;
    std::vector<uint8_t> rx; uint8_t cur = 0; int curbits = 0;

    // protocol
    int tok_pid = 0, tok_ep = 0; bool tok_mine = false;
    uint8_t setup[8]; bool have_setup = false;
    std::vector<uint8_t> ctl_data; size_t ctl_pos = 0; bool ctl_in = false, ctl_status = false, ctl_stall = false;
    int ctl_tgl = 1, ep1_tgl = 0, pending_addr = -1;
    bool await_ack = false; int ack_for = 0;      // 1: a control data packet, 2: the status stage, 3: the interrupt endpoint
    size_t ack_len = 0;

    static uint16_t crc16(const uint8_t *d, size_t n)
    {
        uint16_t c = 0xffff;
        for (size_t i = 0; i < n; i++) for (int b = 0; b < 8; b++) {
            bool x = ((d[i] >> b) & 1) ^ (c & 1);
            c >>= 1; if (x) c ^= 0xA001;
        }
        return (uint16_t)~c;
    }
    static uint8_t crc5(uint16_t v11)
    {
        uint8_t c = 0x1f;
        for (int b = 0; b < 11; b++) {
            bool x = ((v11 >> b) & 1) ^ (c & 1);
            c >>= 1; if (x) c ^= 0x14;
        }
        return (uint8_t)(~c & 0x1f);
    }
    void send(const std::vector<uint8_t> &bytes)
    {
        // SYNC, the bytes least significant bit first with a 0 after six 1s, NRZI, then EOP
        std::vector<int> bits = { 0, 0, 0, 0, 0, 0, 0, 1 };
        int run = 1;
        for (uint8_t by : bytes) for (int b = 0; b < 8; b++) {
            int v = (by >> b) & 1;
            bits.push_back(v);
            if (v) { if (++run == 6) { bits.push_back(0); run = 0; } } else run = 0;
        }
        int lvl = J;
        for (int v : bits) { if (!v) lvl = (lvl == J) ? K : J; tx.push_back((uint8_t)lvl); }
        tx.push_back(SE0); tx.push_back(SE0); tx.push_back(J);
        // The host's packet was seen to end in the middle of its EOP's first SE0 bit: a bit and a half of
        // SE0 are left, and the answer may start two bit times after that at the earliest (7.1.18):
        // four bit times from here is two and a half after the EOP.
        tx_sub = 0; tx_wait = 4 * T;
    }
    void send_hs(uint8_t pid) { send({ (uint8_t)(pid | ((~pid & 0xf) << 4)) }); }
    void send_data(int tgl, const uint8_t *d, size_t n)
    {
        std::vector<uint8_t> p; uint8_t pid = tgl ? 0xB : 0x3;
        p.push_back((uint8_t)(pid | ((~pid & 0xf) << 4)));
        for (size_t i = 0; i < n; i++) p.push_back(d[i]);
        uint16_t c = crc16(d, n); p.push_back((uint8_t)c); p.push_back((uint8_t)(c >> 8));
        send(p);
    }

    void bus_reset()
    {
        resets++; address = 0; configured = false; have_setup = false; ctl_data.clear(); ctl_status = false; ctl_stall = false;
        ep1_tgl = 0; pending_addr = -1; await_ack = false; tx.clear(); tok_mine = false;
    }

    void do_setup()
    {
        uint8_t bm = setup[0], req = setup[1]; uint16_t val = setup[2] | (setup[3] << 8), len = setup[6] | (setup[7] << 8);
        setups++;
        ctl_data.clear(); ctl_pos = 0; ctl_tgl = 1; ctl_stall = false; ctl_status = false;
        ctl_in = (bm & 0x80) != 0;
        if (bm == 0x80 && req == 6) {
            int type = val >> 8;
            if (type == 1) ctl_data = dev_desc;
            else if (type == 2) ctl_data = cfg_desc;
            else ctl_stall = true;
        } else if (bm == 0x81 && req == 6 && (val >> 8) == 0x22) { ctl_data = rep_desc; rdesc_read = true; }
        else if (bm == 0x00 && req == 5) pending_addr = val & 0x7f;
        else if (bm == 0x00 && req == 9) configured = (val != 0);
        else if (bm == 0x21 && req == 0x0a) idle_set = true;
        else if (bm == 0x21 && req == 0x0b) { if (kind == KEYBOARD) protocol_set = true; else ctl_stall = true; }
        else ctl_stall = true;
        if (ctl_stall) stalls++;
        if (ctl_data.size() > len) ctl_data.resize(len);
    }

    void packet()
    {
        if (rx.empty()) return;
        uint8_t pid = rx[0] & 0xf;
        if (((rx[0] >> 4) ^ 0xf) != pid) { errors++, why[1]++; return; }
        if (pid == 0xD || pid == 0x9 || pid == 0x1) {            // SETUP, IN, OUT
            if (rx.size() != 3) { errors++, why[2]++; return; }
            uint16_t v = rx[1] | (rx[2] << 8);
            if (crc5(v & 0x7ff) != (v >> 11)) { errors++, why[3]++; return; }
            tok_pid = pid; tok_ep = (v >> 7) & 0xf; tok_mine = ((v & 0x7f) == address);
            if (!tok_mine) return;
            await_ack = false;
            if (pid == 0x9) {
                ins++;
                if (tok_ep == 0) {
                    if (ctl_stall) { send_hs(0xE); return; }
                    if (!have_setup) { send_hs(0xA); return; }
                    if (ctl_in && !ctl_status) {
                        size_t n = ctl_data.size() - ctl_pos; if (n > 8) n = 8;
                        send_data(ctl_tgl, ctl_data.data() + ctl_pos, n);
                        await_ack = true; ack_for = 1; ack_len = n;
                    } else if (!ctl_in) {                             // the status stage of a request without data
                        send_data(1, nullptr, 0);
                        await_ack = true; ack_for = 2;
                    } else send_hs(0xA);
                } else if (tok_ep == 1 && configured) {
                    if (report_new || always_report) {
                        send_data(ep1_tgl, report.data(), report.size());
                        await_ack = true; ack_for = 3;
                    } else send_hs(0xA);                              // NAK: nothing new
                } else send_hs(0xE);
            }
        } else if (pid == 0x5) {                                   // SOF
        } else if (pid == 0x3 || pid == 0xB) {                     // DATA0, DATA1
            if (!tok_mine) return;
            if (rx.size() < 3) { errors++, why[4]++; return; }
            size_t n = rx.size() - 3;
            uint16_t c = crc16(rx.data() + 1, n);
            if (rx[1 + n] != (uint8_t)c || rx[2 + n] != (uint8_t)(c >> 8)) { errors++, why[5]++; return; }
            if (tok_pid == 0xD) {
                if (pid != 0x3 || n != 8) { errors++, why[6]++; return; }
                for (int i = 0; i < 8; i++) setup[i] = rx[1 + i];
                have_setup = true; do_setup(); send_hs(0x2);
            } else if (tok_pid == 0x1 && tok_ep == 0 && have_setup && ctl_in && n == 0) {
                ctl_status = true; send_hs(0x2);                      // the status stage of a request with data to the host
            } else { errors++, why[7]++; send_hs(0xE); }
            tok_mine = false;
        } else if (pid == 0x2) {                                   // ACK
            if (!await_ack) return;
            await_ack = false;
            if (ack_for == 1) { ctl_pos += ack_len; ctl_tgl ^= 1; }
            else if (ack_for == 2) { if (pending_addr >= 0) { address = pending_addr; pending_addr = -1; } have_setup = false; }
            else if (ack_for == 3) { ep1_tgl ^= 1; report_new = false; reports_sent++; }
        }
    }

    // one 48 MHz clock: the line as it is (whoever drives it)
    void step(bool dp, bool dm)
    {
        if (!attached) return;
        if (!tx.empty()) {
            if (tx_wait) { tx_wait--; }
            else if (++tx_sub == T) { tx_sub = 0; tx.pop_front(); }
            last_line = J; in_packet = false; se0_run = 0; phase = 0;
            return;                     // not listening to itself
        }
        int l = line_of(dp, dm);
        if (l == SE0) { if (++se0_run == 48000) bus_reset(); } else se0_run = 0;
        if (l != last_line) phase = 0; else phase = (phase + 1) % T;
        if (!in_packet) {
            if (last_line == J && l == K) { in_packet = true; prev_level = J; ones = 0; nbits = 0; sync_seen = 0; rx.clear(); cur = 0; curbits = 0; stuff_err = false; phase = 0; }
        }
        last_line = l;
        if (in_packet && phase == T / 2) {
            if (l == SE0) {
                // the end of the packet (or a keep-alive, which has no packet)
                in_packet = false;
                if (sync_seen == 2 && curbits == 0 && !stuff_err) packet();
                else if (sync_seen == 2) errors++, why[8]++;
                last_line = SE0;
                return;
            }
            int bit = (l == prev_level) ? 1 : 0;
            prev_level = l;
            if (sync_seen < 2) {
                // KJKJKJKK: seven 0s and a 1
                if (bit) { if (nbits >= 3) { sync_seen = 2; ones = 1; } else { in_packet = false; } }
                nbits++;
                return;
            }
            if (ones == 6) { if (bit) stuff_err = true; ones = 0; return; }      // the stuffed 0
            if (bit) ones++; else ones = 0;
            cur |= (uint8_t)(bit << curbits);
            if (++curbits == 8) { rx.push_back(cur); cur = 0; curbits = 0; }
        }
    }
};
#endif
