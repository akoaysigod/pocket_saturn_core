// SPDX-License-Identifier: GPL-3.0-or-later
// Independent command and payload deques. Commands contain a base and
// positive word count. The newest queued command may grow until issued.
#include "Vbench.h"
#include <algorithm>
#include <cstdint>
#include <deque>
#include <iostream>
#include <stdexcept>
#include <string>

using namespace std;
struct Word { unsigned addr, data, be; };
struct Burst { unsigned base, count; };

struct Test {
    Vbench d;
    const unsigned aw, cn, mask;
    uint32_t seed;
    deque<Word> words;
    deque<Burst> cmds;
    unsigned active = 0, next_addr = 0, tail = 0, data_tail = 0;
    bool fresh = false;
    string phase;
    unsigned cycle = 0, reqs = 0, takes = 0, pops = 0, merges = 0, blocked = 0;
    unsigned resets = 0, full_cycles = 0, simultaneous = 0, extends = 0;
    unsigned cmd_wrap = 0, data_wrap = 0, merge_wrap = 0, refused = 0;
    unsigned max_burst = 0, max_commands = 0, max_data = 0, reset_write = 0;
    unsigned long_bursts = 0, corner = 0, at_boundary = 0;

    explicit Test(unsigned cfg) : aw(18+cfg), cn(4u<<cfg), mask((1u<<aw)-1),
                                  seed(0x70c9a21bu ^ cfg) {
        d.cfg = cfg;
    }
    void check(bool ok, const string &why) const {
        if (!ok) throw runtime_error("AW="+to_string(aw)+" "+phase+" edge="+
                                     to_string(cycle)+" "+why);
    }
    uint32_t rnd() {
        seed ^= seed<<13;
        seed ^= seed>>17;
        seed ^= seed<<5;
        return seed;
    }
    bool full() const { return cmds.size() >= cn-1 || words.size() >= 28; }
    bool valid() const { return !cmds.empty() && !(cmds.size() == 1 && fresh); }
    bool extends_tail(unsigned a) const {
        return !cmds.empty() && (a&31) && a == ((cmds.back().base + cmds.back().count)&mask);
    }
    void compare() const {
        if (d.mismatch)
            check(false,"lockstep mismatch flags="+to_string(d.mismatch));
        check(bool(d.full) == full() && bool(d.empty) == cmds.empty(), "occupancy flags");
        check(bool(d.m_valid) == valid(), "command visibility");
        if (valid()) {
            check(d.m_addr == cmds.front().base, "burst base");
            check(d.m_len + 1u == cmds.front().count, "burst count");
        }
        if (active) {
            check(!words.empty() && words.front().addr == next_addr, "word order");
            check(words.front().data == d.m_wd_data && words.front().be == d.m_wd_be,
                  "staged data or byte enable");
        }
    }

    // One command may be in flight. The last data beat may coincide
    // with the next command. Posted inputs have no per-request ready.
    void step(bool send, unsigned addr, bool grant, bool consume, bool rst = false) {
        ++cycle;
        addr &= mask;
        d.clk = 0;
        d.rst = rst;
        d.req_valid = send;
        d.req_addr = addr;
        d.req_data = ((cycle*0x875bu) ^ (addr>>2) ^ (addr<<5)) & 65535;
        d.req_be = (cycle ^ (addr>>3)) & 3;
        d.m_wd_pop = consume && active;
        d.m_ready = grant && (active == unsigned(d.m_wd_pop));
        d.eval();
        compare();
        bool take = valid() && d.m_ready;
        if (rst) {
            ++resets;
            reset_write += send;
            words.clear();
            cmds.clear();
            active = tail = data_tail = 0;
            fresh = false;
        } else {
            full_cycles += full();
            blocked += valid() && !d.m_ready;
            simultaneous += take && send && d.m_wd_pop;
            refused += take && send && cmds.size() == 1 && extends_tail(addr);
            if (d.m_wd_pop) {
                ++pops;
                --active;
                next_addr = (next_addr+1) & mask;
                words.pop_front();
            }
            if (take) {
                ++takes;
                check(active == 0, "overlapping active bursts");
                active = cmds.front().count;
                next_addr = cmds.front().base;
                long_bursts += active == 32;
                max_burst = max(max_burst, active);
                cmds.pop_front();
            }
            fresh = false;
            if (send) {
                ++reqs;
                if (extends_tail(addr)) {
                    ++merges;
                    merge_wrap += tail == 0;
                    extends += d.m_valid && !d.m_ready && cmds.size() == 1;
                    ++cmds.back().count;
                    check(cmds.back().count <= 32, "burst overflow");
                } else {
                    if (!cmds.empty() && !addr && cmds.back().base+cmds.back().count == mask+1)
                        ++corner;
                    at_boundary += !(addr&31);
                    cmds.push_back({addr,1});
                    tail = (tail+1)%cn;
                    cmd_wrap += !tail;
                    fresh = true;
                }
                words.push_back({addr,d.req_data,d.req_be});
                data_tail = (data_tail+1)%32;
                data_wrap += !data_tail;
            }
            check(words.size() <= 32 && cmds.size() <= cn,"test overfilled queue");
            max_data = max(max_data,unsigned(words.size()));
            max_commands = max(max_commands,unsigned(cmds.size()));
        }
        check(bool(d.full_n) == full(), "predicted occupancy");
        d.clk = 1;
        d.eval();
        d.clk = 0;
        d.eval();
        compare();
    }

    void drain() {
        unsigned guard = 0;
        while (!cmds.empty() || !words.empty() || active) {
            step(false,0,true,true);
            check(++guard < 128, "drain timeout");
        }
        step(false,0,true,true);
    }
    void run() {
        phase = "reset and maximum burst";
        step(true,mask,false,false,true);
        step(false,0,false,false,true);
        // Deliberately exercise the four reserved data slots past the
        // advisory full watermark. Never exceed physical capacity.
        for (unsigned i=0; i<32; ++i) step(true,0x400+i,false,false);
        for (unsigned i=0; i<17; ++i) step(false,i,false,false);
        drain();

        phase = "address rollover";
        for (unsigned i=0; i<8; ++i) step(true,mask-3+i,false,false);
        drain();
        phase = "command capacity and wrapped merge";
        step(false,0,false,false,true);
        for (unsigned i=0; i<cn; ++i) step(true,64*i,false,false);
        step(true,64*(cn-1)+1,false,false);
        step(true,64*(cn-1)+2,true,false);
        step(true,99,true,true);
        drain();

        phase = "take forbids extension of issued head";
        step(true,0x80,false,false);
        step(false,0,false,false);
        step(true,0x81,true,false);
        step(true,0x82,true,true);
        drain();
        phase = "reset with active data and blocked command";
        for (unsigned i=0; i<6; ++i) step(true,0x200+i,false,false);
        step(true,0x300,true,false);
        step(true,0x301,false,true);
        step(true,0x302,true,true,true);
        drain();

        phase = "seeded randomized load";
        unsigned addr = 0;
        for (unsigned i = 0; i < 220000; ++i) {
            unsigned r = rnd();
            bool reset = i%3187 == 903 || i%10903 == 800;
            bool hold = (i%397 < 56) || (i%7919 >= 7839);
            bool send = reset || (!full() && (r&15) < 13);
            if (send) {
                if ((r>>6&7) < 5) addr = (addr+1)&mask;
                else if (r&1024) addr = (rnd()&mask&~31u) | ((r>>13)&1 ? 31 : 0);
                else addr = rnd()&mask;
            }
            bool grant = !hold && ((r>>16)&7) >= 2;
            bool consume = (i%811 >= 41) && ((r>>20)&7) >= 2;
            step(send,send ? addr : (r&mask),grant,consume,reset);
        }
        drain();
        check(max_burst == 32 && max_commands == cn && max_data == 32 && long_bursts,
              "capacity coverage");
        check(merges && cmd_wrap && data_wrap && merge_wrap && corner && at_boundary &&
              refused && simultaneous && extends && blocked && reset_write && full_cycles,
              "transition coverage");
        cout << "PASS AW=" << aw << " CD=" << (cn==4?2:3) << " DD=5 clocks=" << cycle
             << " resets=" << resets << " reset_req=" << reset_write << " posted=" << reqs
             << " merged=" << merges << " issued=" << takes << " popped=" << pops
             << " blocked=" << blocked << " full=" << full_cycles
             << " issue_pop_post=" << simultaneous << " blocked_extend=" << extends
             << " issued_split=" << refused << " cmd_wrap=" << cmd_wrap
             << " data_wrap=" << data_wrap << " merge_slot_wrap=" << merge_wrap
             << " addr_wrap=" << corner << " longest=" << max_burst
             << " peak_cmd=" << max_commands << " peak_data=" << max_data << "\n";
        d.final();
    }
};

int main() try {
    Verilated::threadContextp()->threads(1);
    Verilated::randReset(0);
    for (unsigned cfg : {0u,1u}) Test(cfg).run();
    cout << "PASS before/after every edge, public pins, state registers, both RAMs and independent deques\n";
    return 0;
} catch (const exception &e) {
    cerr << "FAIL " << e.what() << "\n";
    return 1;
}
