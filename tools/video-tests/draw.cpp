// SPDX-License-Identifier: GPL-3.0-or-later
// Compare each request from the synthesized-source VDP1 with an independent
// per-channel reference, feeding real command records through its VRAM bus.
#include "VVDP1.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <stdexcept>
#include <vector>
using namespace std;
using u16 = uint16_t;
using U = unsigned long long;
constexpr unsigned W = 512, H = 256;
static U allReads, allWrites, allSkipped, allClipped, allOffers, allStalls, allReadsAdded, allHoles,
    allPairs, changed, allChangedSetting;
static U guards[4] = {};
static unsigned seed = 0x8107;
static unsigned rand32() {
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    return seed;
}
static int serial = 0;
static int tick = 0;
static void check(bool ok, const char *what) {
    if (!ok) {
        fprintf(stderr, "Trial %d clock %d: %s\n", serial, tick, what);
        throw runtime_error(what);
    }
}
static u16 reference(u16 fg, u16 bg, u16 shade, int mode, bool precise) {
    bool src = (fg & 0x8000), dst = (bg & 0x8000), g = mode & 4;
    unsigned op = mode & 3;
    unsigned out = (op == 1 ? dst : src || (op == 3 && dst)) ? 0x8000 : 0;
    for (int s = 0; s <= 10; s += 5) {
        int f = (fg >> s) & 31, b = (bg >> s) & 31;
        int c = g ? clamp(f + ((shade >> s) & 31) - 16, 0, 31) : f;
        if (op == 1) c = dst && !g ? b / 2 : b;
        if (op == 2) c /= 2;
        if (op == 3 && dst) c = precise && src ? (c + b) / 2 : c / 2 + b / 2;
        out |= c << s;
    }
    return u16(out);
}
struct Trial {
    int menu;
    bool direct, mesh, sprite, monitor, perturb;
    int op, bg;
    u16 color;
    unsigned pause;
    bool invalidate = false;
};
static void run(Trial t) {
    ++serial;
    VVDP1 d;
    vector<u16> ram(1 << 18), fb(W * H);
    vector<uint8_t> covered(W * H);
    // System clipping, then an ordinary polygon or a normal sprite. END.
    ram[0] = 9;
    ram[10] = 45;
    ram[11] = 34;
    u16 *a = &ram[16];
    a[0] = t.sprite ? 0 : 4;
    a[2] = (t.monitor ? 0x8000 : 0) | (t.mesh ? 0x100 : 0) | 0x80 | (t.sprite ? (5 << 3) : 0) | t.op;
    a[3] = t.color;
    a[4] = 128;
    a[5] = (6 << 8) | 32;
    a[6] = 8;
    a[7] = 6;
    a[8] = 55;
    a[9] = 6;
    a[10] = 55;
    a[11] = 37;
    a[12] = 8;
    a[13] = 37;
    a[14] = 64;
    ram[32] = 0x8000;
    for (int i = 0; i < 4; i++)
        ram[256 + i] = u16(0x4210);
    for (int i = 0; i < 48 * 32; i++)
        ram[512 + i] = (i % 17) ? u16(t.color ^ (i & 0x7fff)) : 0;
    for (unsigned i = 0; i < fb.size(); i++) {
        unsigned x = i % W, y = i / W;
        fb[i] = t.bg == 0   ? 0
                : t.bg == 1 ? 65535
                : t.bg == 2 ? 0x957f
                : t.bg == 3 ? 0x501f
                            : u16((x * 513u + y * 13u) & 0x7fff) | ((x & 1) ? 0x8000 : 0);
    }
    d.RST_N = 0;
    d.RES_N = 0;
    d.CLK = 0;
    d.EN = 1;
    d.DI = 0;
    d.CS_N = 1;
    d.AD_N = 1;
    d.DTEN_N = 1;
    d.REQ_N = 1;
    d.HTIM_N = 1;
    d.VTIM_N = 1;
    d.VOUTI = 0;
    d.FBV_Q = 0;
    d.FBD_Q = 0;
    d.FAST = 0;
    d.BLUR_MESH = 0;
    d.DBG_EXT = 0;
    d.TRANSPARENCY = t.menu;
    d.DIRECT_RGB = t.direct;
    d.VRAM_RDY = 1;
    d.sim_start = 0;
    d.CE_R = d.CE_F = 0;
    unsigned wait = 0, accepted = 0, stores = 0;
    bool pending = false;
    bool finished = false;
    for (tick = 0; tick < 500000; tick++) {
        d.CLK = 0;
        d.RST_N = d.RES_N = tick >= 8;
        d.CE_R = (tick % 2) == 0;
        d.CE_F = !d.CE_R;
        d.DCE_R = (tick % 8) == 0;
        d.DCE_F = (tick % 8) == 4;
        d.sim_start = tick == 26;
        d.FB_RDY = !wait;
        d.VRAM_RDY = !(t.pause && ((rand32() & 7) == 6));
        d.VRAM_Q = ram[d.VRAM_A];
        d.TRANSPARENCY = (!pending || !t.perturb) ? t.menu : 0;
        // A menu change is deferred to the next dot. Losing direct RGB
        // even temporarily must instead disqualify this reply.
        d.DIRECT_RGB = t.direct && (!t.invalidate || !pending || d.sim_draw);
        d.eval();
        const bool read = d.sim_read, draw = d.sim_draw;
        check(!(read && draw), "both request directions");
        bool capture = (!d.sim_wait && (read || draw));
        if (d.sim_wait && (read || draw)) ++allStalls;
        bool doRead = false, doWrite = false;
        unsigned x = d.sim_x, y = d.sim_y;
        unsigned addr = (y % H) * W + (x % W);
        u16 expected = 0;
        if (capture) {
            if (read) pending = true;
            const u16 fg = d.sim_orig;
            const u16 bg = fb[addr];
            const bool in = x <= 45 && y <= 34;
            const bool visible = in && !d.sim_tp;
            const bool hole = t.mesh && ((x ^ y) & 1);
            const bool precision = (t.menu & 1) && t.direct && !t.monitor;
            const bool upgrade = precision && (t.menu & 2) && t.mesh && (t.op & 3) == 0;
            const bool direct = upgrade && !t.invalidate && (fg & 0x8000) && (bg & 0x8000);
            check(d.sim_pmod == a[2], "drawing mode changed");
            check(in == bool(d.sim_inside), "system clip");
            check(read == bool((t.op & 1) || t.monitor || upgrade) || draw, "wrong read mode");
            if (read) {
                doRead = visible && (!hole || (upgrade && (fg & 0x8000)));
                if (doRead && upgrade) ++allReadsAdded;
            }
            if (draw) {
                ++accepted;
                ++allOffers;
                covered[addr] = 1;
                if (!in) ++allClipped;
                if (d.sim_tp) ++allSkipped;
                if ((t.op & 1) || t.monitor || upgrade)
                    check(pending, "write missing a destination request");
                else
                    check(!pending, "write after an unexpected read");
                if (pending && t.perturb) ++allChangedSetting;
                pending = false;
                doWrite = visible && (!hole || direct);
                int operation = direct ? (t.op | 3) : t.op;
                expected = t.monitor
                               ? u16(bg | 0x8000)
                               : reference(fg, bg, d.sim_shade, operation, precision && !t.invalidate);
                if (doWrite && direct) ++allPairs;
                if (doWrite && hole) ++allHoles;
                if (doWrite && expected != reference(fg, bg, d.sim_shade, t.op, false) && !t.monitor)
                    ++changed;
                if (doWrite) ++guards[t.menu];
            }
        }
        d.CLK = 1;
        d.eval();
        if (wait) --wait;
        if (bool(d.FBD_RD) != doRead || d.FBD_WE != (doWrite ? 3 : 0)) {
            fprintf(stderr,
                    "x %u y %u state %u got rd %u we %u expected %d %d rdphase %d draw %d TP %d\n", x, y,
                    d.sim_cmd, d.FBD_RD, d.FBD_WE, doRead, doWrite, read, draw, d.sim_tp);
            check(false, "framebuffer request");
        }
        if (doRead || doWrite) {
            check(d.FBD_A == addr, "framebuffer address");
            wait = t.pause ? rand32() % t.pause : 0;
            if (doRead) {
                d.FBD_Q = fb[addr];
                ++allReads;
            }
            if (doWrite) {
                if (expected != d.FBD_D) {
                    fprintf(stderr, "x %u y %u background %04x expected %04x got %04x op %d mode %d\n",
                            x, y, fb[addr], expected, d.FBD_D, t.op, t.menu);
                    check(false, "color");
                }
                fb[addr] = expected;
                ++stores;
                ++allWrites;
            }
        }
        if (d.sim_done && tick > 28) {
            finished = true;
            break;
        }
    }
    if (!finished || !accepted)
        fprintf(stderr, "incomplete cmd %u addr %u offers %u\n", d.sim_cmd, d.sim_addr, accepted);
    check(finished && accepted, "command completion");
    check(!pending, "pending at END");
    if (!t.sprite) {
        for (unsigned y = 6; y <= 34; y++)
            for (unsigned x = 8; x <= 45; x++)
                check(covered[y * W + x], "coverage gap");
        check(stores >= 551, "empty polygon");
    }
    d.final();
}
int check_draws() {
    try {
        for (bool sprite : {false, true})
            for (int mode : {0, 1, 2, 3})
                run({mode, true, true, sprite, false, false, 0, 2, 65535, 0});
        for (int mode = 0; mode < 4; mode++)
            for (bool direct : {false, true})
                for (int op = 0; op < 8; op++)
                    for (int bg = 0; bg < 5; bg++) {
                        bool mesh = !(bg == 3 && mode != 3);
                        run({mode, direct, mesh, ((bg + op) & 1) != 0, false, false, op, bg, 65535, 12});
                        if (bg == 1) run({mode, direct, mesh, false, false, false, op, bg, 0x3def, 7});
                    }
        for (int mode = 0; mode < 4; mode++)
            for (bool sprite : {false, true}) {
                run({mode, true, true, sprite, true, false, 0, 3, 0xf39f, 10});
                run({mode, true, true, sprite, false, true, 0, 4, 0xbfc7, 19});
                run({mode, true, true, sprite, false, true, 3, 2, 0xbfc7, 19});
            }
        for (bool sprite : {false, true})
            for (int op : {0, 3, 4, 7})
                run({3, true, true, sprite, false, false, op, 2, 0xbfc7, 19, true});
        check(allPairs && allHoles && changed && allChangedSetting && allSkipped, "positive controls");
        for (unsigned i = 0; i < 4; i++)
            check(guards[i] > 10000, "incomplete modes");
        printf("PASS VDP1 %d command lists, %llu dots, %llu reads, %llu writes, %llu clipped, %llu "
               "transparent, %llu stalled clocks\n",
               serial, allOffers, allReads, allWrites,
               allClipped, allSkipped, allStalls);
        printf("PASS %llu extra mesh reads, %llu RGB pairs, %llu filled holes, %llu changed colors, "
               "%llu mid-read setting checks\n",
               allReadsAdded, allPairs, allHoles, changed,
               allChangedSetting);
    } catch (const exception &e) {
        fprintf(stderr, "%s\n", e.what());
        return 1;
    }
    return 0;
}
