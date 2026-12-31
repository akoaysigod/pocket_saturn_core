// SPDX-License-Identifier: GPL-3.0-or-later
// VDP1 conflict regression. Real draw logic, VDP1 bus pins and frame changes.
// Only the initial FRAME_START is injected. Framebuffer timing is modeled.
#include "VVDP1.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>
using namespace std;
using u16 = uint16_t;
constexpr unsigned W = 512, H = 256;
constexpr u16 FG = 0xf8c3, DMA_DATA = 0x9298;
enum Event { NONE, BURST, SWAP, TVM1, TVM2, EVENTS };
#ifdef CHECK_FORMAT
int check_draws();
static unsigned mode_checks[3] = {}, mode_edges = 0;
#endif
const char *names[] = {"clean", "burst", "swap", "TVM1", "TVM2"};
static FILE *trace;
static int tick, trial;
static Event ev;
static void check(bool ok, const char *msg) {
    if (!ok) {
        fprintf(stderr, "FAIL %s trial=%d clock=%d %s\n", names[ev], trial, tick, msg);
        exit(1);
    }
}
static u16 avg(u16 a, u16 b) {
    unsigned out = 0x8000;
    for (int s = 0; s <= 10; s += 5)
        out |= ((((a >> s) & 31) + ((b >> s) & 31)) / 2) << s;
    return u16(out);
}
struct Stats {
    unsigned runs = 0, reads = 0, blocked = 0, stalls = 0, cpu = 0, switches = 0, during = 0, writes = 0;
    unsigned blends = 0, holes = 0, stale = 0, staleHoles = 0, crossEdge = 0, tvmEdge = 0;
};
struct Pair {
    int rd = -1;
    unsigned addr = 0, bank = 0, tvm = 0;
    u16 bg = 0;
    bool changed = false;
};
// Reproduce SCU's B-bus address high, address low, data and end phases.
// BREQ_N pulses for one sys clock. Address and data change on CE_R.
struct Bus {
    enum { IDLE, HIGH, LOW, DATA, END, FINISHED } phase = IDLE;
    unsigned requests = 0;
    void update(VVDP1 &d, int begin, bool wasReady) {
        d.REQ_N = 1;
        if (!d.CE_R || (ev != BURST && ev != TVM1 && ev != TVM2)) return;
        switch (phase) {
        case IDLE:
            if (tick != begin) return;
            d.CS_N = 0;
            d.DTEN_N = d.AD_N = 1;
            d.DI = ev == BURST ? 0x3400 : 0x0800;
            phase = HIGH;
            break;
        case HIGH:
            if (ev != BURST && !wasReady) return;
            d.DI = ev == BURST ? 0x80a0 : 0x8000;
            phase = LOW;
            break;
        case LOW:
            d.AD_N = 0;
            if (!wasReady) return;
            d.DI = ev == BURST ? DMA_DATA : (ev == TVM1 ? 1 : 2);
            d.DTEN_N = d.REQ_N = 0;
            ++requests;
            phase = DATA;
            break;
        case DATA:
            d.DTEN_N = 1;
            if (ev == BURST) {
                phase = END;
                break;
            }
            [[fallthrough]];
        case END:
            d.CS_N = 1;
            phase = FINISHED;
            break;
        default:
            break;
        }
    }
};
static void record(const VVDP1 &d) {
    // Compare every external output per sys clock between the separate builds.
    const uint32_t fields[] = {d.DO,      d.RDY_N,    d.IRQ_N,        d.VOUTO,        d.VRAM_A,
                               d.VRAM_D,  d.VRAM_WE,  d.VRAM_RD,      d.VRAM_BLEN,    d.FBD_A,
                               d.FBD_D,   d.FBD_WE,   d.FBD_RD,       d.FBV_A,        d.FBE_WE,
                               d.FBE_D,   d.FB_SEL_O, d.FBV_VB,       d.FB_MODE3,     d.sim_done,
                               d.sim_cmd, d.sim_addr, (unsigned)tick, (unsigned)trial};
    check(fwrite(fields, sizeof(fields), 1, trace) == 1, "trace");
}
static void run(Stats &st, unsigned phase, bool enhanced, int control = 0) {
    ++trial;
    ++st.runs;
    VVDP1 d;
    vector<u16> ram(1 << 18), fb[2] = {vector<u16>(W * H), vector<u16>(W * H)};
    // System clip, solid RGB polygon over a differently colored target, END.
    ram[0] = 9;
    ram[10] = 45;
    ram[11] = 34;
    u16 *a = &ram[16];
    a[0] = 4;
    a[2] = 0x180;
    a[3] = FG;
    a[6] = 8;
    a[7] = 6;
    a[8] = 39;
    a[9] = 6;
    a[10] = 39;
    a[11] = 12;
    a[12] = 8;
    a[13] = 12;
    ram[32] = 0x8000;
    for (unsigned i = 0; i < W * H; i++) {
        fb[0][i] = (ev == SWAP) ? 0 : u16(0x9a50 + (i & 63));
        fb[1][i] = u16(0x8200 + ((i * 73) & 0x3ff));
    }
    // In some trials all checker holes hold palette words, on others a clear.
    if (ev == BURST && (phase % 3))
        for (unsigned i = 0; i < W * H; i++)
            if ((i ^ (i / W)) & 1) fb[1][i] = (phase % 3 == 1) ? 0 : 0x2412;
    d.RST_N = d.RES_N = d.CLK = 0;
    d.EN = 1;
    d.DI = 0;
    d.CS_N = d.AD_N = d.DTEN_N = d.REQ_N = 1;
    d.HTIM_N = 1;
    d.VTIM_N = 0;
    d.VOUTI = 0;
    d.FBV_Q = 0;
    d.FBD_Q = 0x83ff;
    d.FAST = d.BLUR_MESH = d.DBG_EXT = 0;
    d.TRANSPARENCY = enhanced ? 3 : (control == 1 ? 2 : control == 2 ? 3 : 0);
    d.DIRECT_RGB = control != 2;
    d.VRAM_RDY = 1;
    d.sim_start = d.CE_R = d.CE_F = 0;
    Bus bus;
    Pair pair;
    const int begin = 242 + phase * 2;
    const int latency = 5 + phase % 17;
    int response = -1, readyAt = 0;
    u16 value = 0;
    bool done = false;
    unsigned written = 0, cpus = 0, switches = 0;
    for (tick = 0; tick < 30000; tick++) {
        d.CLK = 0;
        d.RST_N = d.RES_N = tick >= 8;
        d.CE_R = (tick % 2) == 0;
        d.CE_F = !d.CE_R;
        d.DCE_R = (tick % 8) == 0;
        d.DCE_F = (tick % 8) == 4;
        d.VTIM_N = tick >= 24;
        d.HTIM_N = ev != SWAP || tick < begin || tick >= begin + 320;
        d.sim_start = tick == 26;
        if (tick == response) {
            d.FBD_Q = value;
            response = -1;
        }
        d.FB_RDY = tick >= readyAt;
        d.VRAM_Q = ram[d.VRAM_A];
#ifdef CHECK_FORMAT
        if (enhanced) d.FBV_Q = (0xa5c3u + 137 * tick) & 0xffff;
#endif
        d.eval();
        const bool wasReady = !d.RDY_N;
        const bool cpu = d.sim_cpuwp;
        const bool read = d.sim_read, draw = d.sim_draw;
        const bool blocked = d.sim_burst;
        const bool waiting = d.sim_wait;
        const unsigned x = d.sim_x, y = d.sim_y, mode = d.sim_tvm, bank = !d.FB_SEL_O;
        const bool hole = (x ^ y) & 1;
        const bool validDraw = draw && d.sim_inside && !d.sim_tp && !d.sim_ec;
        const unsigned addr = (y % H) * W + ((x >> (mode & 1)) % W);
        if ((read || draw) && waiting) ++st.stalls;
        if (read && blocked) ++st.blocked;
        d.CLK = 1;
        d.eval();
#ifdef CHECK_FORMAT
        if (tick >= 9) {
            check(mode <= 2 && bool(d.VOUT_HIGH) == (mode == 1), "misaligned high-resolution signal");
            // DCLK is set *after* DCE_R and cleared *after* DCE_F.
            const bool upper = tick % 8 >= 1 && tick % 8 <= 4;
            const unsigned word =
                mode == 1 ? (0xff00u | ((d.FBV_Q >> (upper ? 8 : 0)) & 255u)) : d.FBV_Q;
            check(d.VOUTO == word, "misaligned VDP1 display word");
            ++mode_checks[mode];
            if (mode != d.sim_tvm) ++mode_edges;
        }
#endif
        if (!enhanced) record(d);
        // The external request register captures FB_SEL alongside FBD_A, WE, RD.
        const unsigned phys = !d.FB_SEL_O;
        if (mode != d.sim_tvm || bank != phys) {
            ++switches;
            ++st.switches;
            // TVMR selects lane/address from its value before this edge. An
            // already issued write still has its original physical target.
            // FB_SEL is different. The external memory sees its new value.
            if (pair.rd >= 0) {
                if (mode != d.sim_tvm && d.FBD_WE && !cpu && bank == phys)
                    ++st.tvmEdge;
                else {
                    pair.changed = true;
                    ++st.during;
                }
            }
        }
        if (d.FBD_RD) {
            check(enhanced && read && !cpu && !blocked && !d.FBD_WE && response < 0,
                  "unexpected draw read");
            check(d.FBD_A == addr, "read address");
            ++st.reads;
            pair = {tick, d.FBD_A, phys, mode, fb[phys][d.FBD_A], false};
            value = pair.bg;
            response = readyAt = tick + latency;
        }
        if (d.FBD_WE) {
            check(d.FB_RDY, "write while external memory busy");
            if (cpu) {
                check(ev == BURST && d.FBD_A == 0xa0 && d.FBD_D == DMA_DATA && d.FBD_WE == 3,
                      "DMA transaction");
                ++st.cpu;
                ++cpus;
            } else {
                check(validDraw && !blocked, "write without draw permission");
                const unsigned dst = addr;
                const unsigned lanes = mode & 1 ? (x & 1 ? 1u : 2u) : 3u;
                check(d.FBD_A == dst && d.FBD_WE == lanes, "draw address or byte enables");
                ++written;
                ++st.writes;
                const bool paired = pair.rd >= 0 && !pair.changed && !mode && !pair.tvm &&
                                    pair.bank == phys && pair.addr == dst && (pair.bg & 0x8000);
                const u16 native = mode & 1 ? u16((FG & 255) * 257) : FG;
                const bool source = !hole && d.FBD_D == native;
                if (!enhanced)
                    check(source, "native checker");
                else if (paired && d.FBD_D == avg(FG, pair.bg)) {
                    ++st.blends;
                    if (hole) ++st.holes;
                } else if (!source) {
                    ++st.stale;
                    if (hole) ++st.staleHoles;
                    if (phys != bank) ++st.crossEdge;
                    if (st.stale <= 5)
                        printf("STALE %s phase=%u t=%d x=%u y=%u rd=%d old=%04x written=%04x "
                               "target=%04x bank=%u->%u TVM=%u->%u hole=%d\n",
                               names[ev], phase, tick, x, y, pair.rd, pair.bg, d.FBD_D, fb[phys][dst],
                               pair.bank, phys, pair.tvm, mode, int(hole));
                }
            }
            auto &word = fb[phys][d.FBD_A];
            if (d.FBD_WE & 1) word = (word & 0xff00) | (d.FBD_D & 255);
            if (d.FBD_WE & 2) word = (word & 255) | (d.FBD_D & 0xff00);
            readyAt = tick + 2 + phase % 4;
        }
        if (draw && !waiting) {
            if (enhanced && ev == NONE && validDraw)
                check(d.FBD_WE == 3 && pair.rd >= 0, "lost clean mesh");
            pair = {};
        }
        bus.update(d, begin, wasReady);
        if (d.sim_done && tick > 28) {
            done = true;
            break;
        }
    }
    check(done && written, "command completion");
    check((ev != BURST || cpus == 1) && ((ev != TVM1 && ev != TVM2 && ev != SWAP) || switches == 1),
          "missing external event");
    d.final();
}
int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    trace = fopen("original.trace", "wb");
    check(trace, "open control trace");
    Stats ctl;
    for (int e = 0; e < EVENTS; e++) {
        ev = Event(e);
        for (unsigned phase = 0; phase < 24; phase++)
            run(ctl, phase, false, phase % 3);
    }
    check(fclose(trace) == 0, "close trace");
    printf("PASS %d control trials, %u writes, %u DMA writes, %u bank/layout switches\n", trial,
           ctl.writes, ctl.cpu, ctl.switches);
#ifdef CHECK_FORMAT
    for (int e = 0; e < EVENTS; e++) {
        ev = Event(e);
        Stats s;
        for (unsigned phase = 0; phase < (ev == NONE ? 4u : 64u); phase++)
            run(s, phase, true);
        printf("CASE %s runs=%u reads=%u burst_overlap=%u stalls=%u CPU=%u transitions=%u pending=%u "
               "blends=%u filled=%u stale=%u stale_holes=%u swap_at_write=%u valid_tvm_edge=%u\n",
               names[ev], s.runs, s.reads, s.blocked, s.stalls, s.cpu, s.switches, s.during, s.blends,
               s.holes, s.stale, s.staleHoles, s.crossEdge, s.tvmEdge);
        check(s.reads && s.blends && s.holes && s.stalls, "missing controls");
        if (ev == NONE) check(s.reads == s.blends, "clean RGB pairs did not all blend");
        if (ev >= SWAP) check(s.during > 0, "no overlapping read");
        if (ev == BURST) check(s.cpu == s.runs, "no DMA writes");
        check(!s.stale, "stale framebuffer blend");
    }
    check(mode_checks[0] && mode_checks[1] && mode_checks[2] && mode_edges, "missing framebuffer modes");
    printf("PASS VOUT_HIGH and VOUTO TVM0=%u TVM1=%u TVM2=%u transitions=%u\n", mode_checks[0],
           mode_checks[1], mode_checks[2], mode_edges);
    puts("PASS no stale mesh writes");
    return check_draws();
#endif
}
