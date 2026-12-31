// SPDX-License-Identifier: GPL-3.0-only
#include "Vdraw.h"
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <string>
#include <vector>

using W = uint16_t;
static unsigned sys;
static const char *name = "reset";
static void require(bool ok, const char *reason) {
    if (!ok) {
        std::fprintf(stderr, "FAIL %s at %u: %s\n", name, sys, reason);
        std::exit(1);
    }
}
static void tick(Vdraw &d) {
    // The system clock and memory clock rise together every other memory clock.
    d.CLK = 1;
    d.clk_ram = 1;
    d.eval();
    d.clk_ram = 0;
    d.eval();
    d.CLK = 0;
    d.clk_ram = 1;
    d.eval();
    d.clk_ram = 0;
    d.eval();
    require(!d.overflow, "queue overflow");
}
static std::vector<W> flash(const char *file) {
    FILE *p = std::fopen(file, "rb");
    require(p != nullptr, "scene open");
    std::vector<W> v(1 << 18);
    for (int i = 0; i < 147456 / 2; ++i) {
        int x = std::fgetc(p), y = std::fgetc(p);
        require(x >= 0 && y >= 0, "scene truncated");
        v[i] = W(x << 8 | y);
    }
    require(std::fgetc(p) == EOF && !std::fclose(p), "scene length");
    return v;
}

static std::array<W, 1 << 18> fb{};
static void render(Vdraw &d, const char *title, int setting, bool fetch, bool high = false,
                   bool direct = true, bool mixed = false, bool competing = false, bool gap = false,
                   unsigned toggle = 0) {
    name = title;
    auto vram = flash(high ? "scene1.bin" : "scene0.bin");
    if (mixed)
        for (unsigned y = 73; y < 131; ++y)
            for (unsigned x = 19; x < 149; ++x)
                if ((x & 3) < 2)
                    vram[2048 + 320 * y + x] = (x & 1) ? 0x75 : 0;
    unsigned pending = 0, writes = 0, reads = 0, responses = 0, stalls = 0, irq = 0;
    uint64_t sequence = 0xcbf29ce484222325ULL;
    d.fetch = fetch;
    d.TRANSPARENCY = setting;
    d.DIRECT_RGB = direct;
    d.competing = competing;
    d.gap = gap;
    W expected = 0;
    for (sys = 0; sys < 3000000; ++sys) {
        d.RST_N = d.RES_N = sys >= 8;
        d.CE_R = !(sys & 1);
        d.CE_F = sys & 1;
        d.DCE_R = sys % 8 == 0;
        d.DCE_F = sys % 8 == 4;
        d.VTIM_N = sys >= 24 && !irq;
        if (toggle)
            d.fetch = (sys / toggle) & 1;
        unsigned row = sys / 1708;
        d.raster = (((row + 255) & 255) << 9) | ((sys % 1708) / 4);
        d.DI = 0;
        d.CS_N = d.AD_N = d.DTEN_N = d.REQ_N = 1;
        // Standard VDP1 TVMR and PTMR single-list setup.
        if (sys >= 40 && sys < 72 && (sys % 16) >= 8 && (sys % 16) < 14) {
            bool start = sys >= 56;
            unsigned x = (sys % 16) - 8;
            d.CS_N = 0;
            d.DI = x < 2 ? 0x0800 : x < 4 ? (start ? 0x8002 : 0x8000) : (start ? 1 : high);
            if (x >= 4)
                d.AD_N = d.DTEN_N = 0;
            if (x == 4)
                d.REQ_N = 0;
        }
        d.VRAM_Q = vram[d.VRAM_A];
        d.eval();
        stalls += !d.FB_RDY;
        if (pending && d.FB_RDY) {
            if (d.FBD_Q != expected)
                std::fprintf(stderr, "reply %04x expected %04x request %u\n", d.FBD_Q, expected, pending);
            require(d.FBD_Q == expected, "read result");
            pending = 0;
            ++responses;
        }
        tick(d);
        require(!d.VRAM_WE, "unexpected pattern write");
        if (sys >= 56)
            require(d.VOUT_HIGH == high, "TVMR mismatch");
        if (sys > 24 && d.FBE_WE)
            require(false, "unexpected erase");
        if (d.FBD_RD || d.FBD_WE) {
            require(!pending && !(d.FBD_RD && d.FBD_WE), "overlapping requests");
            unsigned addr = (d.FB_SEL << 17) | d.FBD_A;
            W &cell = fb[addr];
            require((d.FBD_A % 512) < 320 && d.FBD_A / 512 < 224, "outside active area");
            if (d.FBD_RD) {
                require(!high, "unexpected high-res read");
                ++reads;
                expected = cell;
                pending = sys;
            } else {
                require(high ? (d.FBD_WE == 1 || d.FBD_WE == 2) : d.FBD_WE == 3, "mask");
                ++writes;
                if (d.FBD_WE & 1)
                    cell = (cell & 0xff00) | (d.FBD_D & 255);
                if (d.FBD_WE & 2)
                    cell = (cell & 0xff) | (d.FBD_D & 0xff00);
            }
            W visible = cell;
            if (d.FBD_WE == 1)
                visible &= 0xff;
            if (d.FBD_WE == 2)
                visible &= 0xff00;
            sequence = (sequence ^ (uint64_t(addr) << 20 | d.FBD_WE << 16 | visible)) * 1099511628211ULL;
        }
        if (sys >= 80 && !d.IRQ_N && !irq)
            irq = sys;
        if (irq && sys >= irq + 64 && d.idle)
            break;
    }
    require(sys < 3000000 && irq && writes, "list completion");
    require(reads == responses && !pending, "missing read");
    unsigned planned = high ? 0 : 144 * 23 + ((setting == 3 && direct) ? 130 * 58 : 0);
    require(reads == planned, "read count");
    if (d.flags)
        std::fprintf(stderr, "flags %s %x\n", name, unsigned(d.flags));
    require(!d.flags, "display underrun, PHY wait or queue fault");
    require(!competing || d.displays > 100, "missing scanout");
    FILE *out = std::fopen((std::string(name) + ".fb").c_str(), "wb");
    require(out, "image");
    for (unsigned i = 0; i < fb.size(); ++i) {
        d.inspect = i;
        d.eval();
        if (d.pixel != fb[i]) {
            std::fprintf(stderr, "memory %05x %04x expected %04x draw die %d\n", i, d.pixel, fb[i],
                         int(d.FB_SEL));
            require(false, "physical memory");
        }
        if ((i >> 17) == d.FB_SEL) {
            require(std::fputc(d.pixel >> 8, out) != EOF && std::fputc(d.pixel & 255, out) != EOF,
                    "image write");
        }
    }
    require(!std::fclose(out), "image close");
    std::printf("%s,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%016llx\n", name, irq, stalls, reads, writes, d.rd_bursts,
                d.rd_words, d.wr_bursts, d.wr_words, d.displays, d.flags, (unsigned long long)sequence);
    std::fflush(stdout);
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vdraw d;
    d.rst = 1;
    d.RST_N = d.RES_N = d.CLK = d.clk_ram = 0;
    d.CS_N = d.AD_N = d.DTEN_N = d.REQ_N = 1;
    d.eval();
    for (sys = 0; sys < 1900000; ++sys) {
        d.rst = sys < 9;
        tick(d);
        if (sys >= 16 && d.ready && d.idle)
            break;
    }
    require(sys < 1900000, "PSRAM initialization");
    std::puts("scene,cycles,stall,reads,writes,bursts,words,out_bursts,out_words,display,flags,sequence");
    render(d, "rgb0", 0, true);
    render(d, "rgb1", 1, true);
    render(d, "reserved", 2, true);
    render(d, "disabled", 3, false);
    render(d, "rgb3", 3, true);
    render(d, "mixed", 3, true, false, true, true);
    render(d, "nodirect", 3, true, false, false);
    render(d, "scan", 3, true, false, true, false, true);
    render(d, "scan_gap", 3, true, false, true, false, true, true);
    render(d, "toggle", 3, true, false, true, false, true, true, 31);
    render(d, "slowtoggle", 3, true, false, true, false, true, true, 509);
    render(d, "typeC0", 0, true, true, false);
    render(d, "typeC3", 3, true, true, true);
    d.final();
}
