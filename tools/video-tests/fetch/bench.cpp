// SPDX-License-Identifier: GPL-3.0-or-later
// Real controller, queue pair and PHY. Only the external chips and clients are models.
#include "Vbench_top.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <stdexcept>
#include <vector>

using Word = uint16_t;
using Count = uint64_t;
static constexpr unsigned F = 1u << 17, TOTAL = F * 4;
static Word merge(Word before, unsigned be, Word data) {
    unsigned m = (be & 1 ? 255 : 0) | (be & 2 ? 65280 : 0);
    return (before & ~m) | (data & m);
}
struct Stats {
    Count draw=0, cpu=0, writes=0, masked=0, erase=0, visible=0, stalls=0;
    Count latency=0, worst=0, reads=0, words=0, refresh=0, wcmd=0, wwords=0, holes=0;
};
struct Simulation {
    Vbench_top d;
    // Four bank offsets (two dies x A17). Only the pins update ram.
    std::vector<Word> ram = std::vector<Word>(TOTAL);
    std::vector<Word> expected = std::vector<Word>(TOTAL);
    Count time=0, start=0, checks=0, allReplies=0, allDisplays=0;
    Stats s;
    const char *label="power";
    unsigned clearWords=0, launches=0, resets=0;
    bool accepting=false, stable=false, busy=false;
    Word q=0, held=0;
    struct Command {
        bool active=false, we=false, addressed=false, queued=false;
        unsigned base=0, n=0, phase=0, latency=0, data=0, be=0, pins=0, replies=0;
    } c;
    void check(bool ok, const char *reason, unsigned addr=0, unsigned got=0, unsigned want=0) {
        if(ok)return;
        std::fprintf(stderr,"FAIL %s t=%llu %s addr=%05x got=%x expected=%x cmd=%05x n=%u k=%u pin=%u rsp=%u sel=%u flags=%02x\n",
            label,(unsigned long long)time,reason,addr,got,want,c.base,c.n,c.phase,c.pins,c.replies,
            d.FB_SEL,d.dbg_flags);
        throw std::runtime_error(reason);
    }
    static unsigned physical(unsigned address) {
        return ((address >> 22) << 18) | (address & 0x3ffff);
    }
    unsigned bank(bool display) const {
        // A6 layout table, indexed by framebuffer number (FB_SEL is display).
        static constexpr unsigned region[4][2]={{2,0},{1,0},{2,3},{0,2}};
        return F*region[d.dbg_layout][display ? d.FB_SEL : !d.FB_SEL];
    }
    // Sample command handshakes immediately before clk_ram. A last read
    // response and the next command may be accepted on the same edge.
    void command() {
        check(!d.rd_last || d.rd_valid,"last without data");
        if(d.rd_valid){
            check(c.active && !c.we && c.replies<c.pins,"spurious PHY reply");
            unsigned a=c.base+c.replies++;
            check(d.rd_data==ram[a],"PHY read data",a,d.rd_data,ram[a]);
            check(d.rd_last==(c.replies==c.n),"PHY last");
            if(d.rd_last)c.active=false;
        }
        if(d.wd_pop){
            check(c.active && c.we && !c.queued && c.pins<c.n,"write FIFO underflow");
            c.queued=true;c.data=d.wd_data;c.be=d.wd_be;
        }
        if(!d.cmd_take)return;
        check(!c.active,"overlapping commands");
        check(!(d.cmd_addr & 0x3c0000),"address above FB aperture",d.cmd_addr);
        check((d.cmd_addr&31)+d.cmd_len<32,"burst crosses block",d.cmd_addr);
        c={};c.active=true;c.we=d.cmd_we;c.base=physical(d.cmd_addr);c.n=d.cmd_len+1;
        if(!d.ready){
            check(c.we && c.base==clearWords && c.n==32,"clear order",c.base,c.n,32);
            clearWords+=c.n;
        } else if(c.we){
            ++s.wcmd;s.wwords+=c.n;
        } else {
            ++s.reads;s.words+=c.n;
        }
    }
    // Multiplexed PSRAM bus. At K0 latch the address. Return the first
    // word after K2 (K4 on refresh). Accept the first write at K3.
    void pins() {
        d.cram1_wait=1;d.cram1_dq_in=0xd15c;
        if(!d.cfg || d.cram1_cre || (d.cram1_ce0_n && d.cram1_ce1_n))return;
        check(c.active && (d.cram1_ce0_n!=d.cram1_ce1_n),"chip select");
        check(!d.cram1_we_n==c.we,"WE changed during burst");
        if(!d.cram1_adv_n){
            unsigned a=(unsigned(d.cram1_ce0_n)<<18)|(d.cram1_a<<16)|d.cram1_dq_out;
            check(!c.addressed && d.cram1_dq_oe && d.cram1_oe_n,"address phase");
            check(a==c.base,"pin address",a,a,c.base);
            c.addressed=true;
            bool refresh=!c.we && (++launches%7==2);
            c.latency=refresh ? 4 : 2;
            s.refresh+=refresh;
            return;
        }
        check(c.addressed,"data without address");
        ++c.phase;
        if(c.phase<c.latency)return;
        d.cram1_wait=0;
        if(!c.we) {
            check(!d.cram1_dq_oe && !d.cram1_oe_n && !d.cram1_lb_n && !d.cram1_ub_n,"read bus direction");
            if(c.phase>c.latency)++c.pins;
            check(c.pins<=c.n,"read overrun");
            if(c.pins<c.n)d.cram1_dq_in=ram[c.base+c.pins];
        } else if(c.phase>c.latency) {
            unsigned a=c.base+c.pins, be=(!d.cram1_lb_n) | (!d.cram1_ub_n<<1);
            check(d.cram1_dq_oe && d.cram1_oe_n && c.queued,"undriven write",a);
            check(be==c.be && c.data==d.cram1_dq_out,"write bus mismatch",a,d.cram1_dq_out,c.data);
            if(!d.ready)check(be==3 && !d.cram1_dq_out,"bad power-on clear",a);
            else s.holes+=be==0;
            ram[a]=merge(ram[a],be,d.cram1_dq_out);
            c.queued=false;
            if(++c.pins==c.n)c.active=false;
        }
    }
    void edge(bool sys) {
        d.clk_ram=0;d.eval();
        if(!d.rst){
            check(!d.overflow,"queue overflow");
            command();
        }
        d.clk_ram=1;d.clk_sys=sys;d.eval();
        if(!d.rst){
            if(d.cram1_clk)pins();
            check(d.sram_idle && !d.dbg_flags,"sticky error or SRAM active",0,d.dbg_flags);
            if(stable && !busy)check(held==d.FBD_Q,"unsolicited draw reply",d.FBD_A,d.FBD_Q,held);
        }
    }
    // 352 active words, eight sys clocks per dot, 455 dots per line.
    // The display sees the buffered original before each erase write.
    unsigned remaining=0, elapsed=0;
    bool eraseLine=false;
    static constexpr unsigned DOT=8, LINE=455*DOT, WIDTH=352;
    void tick() {
        check(++time<8000000,"clock watchdog");
        bool visible=false;
        if(remaining){
            unsigned y=elapsed/LINE,x=elapsed%LINE/DOT;
            visible=x<WIDTH;
            d.FBV_A=y*512+x;
            d.FBE_WE=visible && eraseLine && elapsed%DOT==DOT-1;
        }
        unsigned a=bank(true)+d.FBV_A;
        Word before=expected[a];
        if(d.FBE_WE){expected[a]=d.FBE_D;++s.erase;}
        edge(false);
        // Value sampled by the VDP1 at the next rising clk_sys.
        accepting=d.FB_RDY;q=d.FBD_Q;
        edge(true);
        if(visible){
            check(d.FBV_Q==before,"line buffer",a,d.FBV_Q,before);
            ++s.visible;++allDisplays;
        }
        if(remaining){
            d.FBE_WE=0;++elapsed;
            if(!--remaining)d.FBV_VB=1;
        }
    }
    void wait(unsigned n){while(n--)tick();}
    void permit() {
        Count t=time;
        while(!accepting){tick();++s.stalls;check(time-t<8192,"queue stall timeout");}
    }
    void audit(){
        check(!remaining && !busy && d.FBV_VB,"unfinished traffic");
        wait(4);
        Count t=time;
        while(!d.idle || c.active || !accepting){
            tick();check(time-t<8192,"drain timeout");
        }
        wait(3);
        check(d.idle && !c.active && d.ready,"idle status");
        for(unsigned a=0;a<TOTAL;a++)
            check(ram[a]==expected[a],"memory scoreboard",a,ram[a],expected[a]);
        ++checks;
    }
    void reset(){
        ++resets;
        d.rst=1;d.dbg_crst=1;d.FBV_VB=1;d.FB_SEL=0;
        d.dbg_layout=d.dbg_gap2=d.dbg_wcoff=0;
        d.FBD_RD=d.FBD_WE=d.FBE_WE=0;
        d.cram1_wait=1;
        c={};stable=busy=false;clearWords=0;
        std::fill(ram.begin(),ram.end(),Word(0x96a5));
        std::fill(expected.begin(),expected.end(),Word(0));
        wait(5);d.rst=0;
        Count t=time;
        while(!d.ready){tick();check(time-t<700000,"startup timeout");}
        check(clearWords==TOTAL,"short clear");
        d.dbg_crst=0;
        audit();
    }
    void write(unsigned a, Word w, unsigned be=3){
        permit();
        check(a<F && be && be<=3,"write arguments");
        ++s.writes;s.masked+=be!=3;
        d.FBD_A=a;d.FBD_D=w;d.FBD_WE=be;
        auto &ref=expected[bank(false)+a];
        ref=merge(ref,be,w);
        tick();d.FBD_WE=0;tick();  // FS_DRAW / FS_CPU_WRITE then FS_IDLE
    }
    Word read(unsigned a,bool cpu=false,bool swapPending=false) {
        permit();
        check(a<F,"read address");
        unsigned addr=bank(false)+a;
        Word want=expected[addr];
        Count t=time;
        busy=true;d.FBD_A=a;d.FBD_RD=1;tick();
        if(!cpu)d.FBD_RD=0;
        if(swapPending){
            for(int i=0;i<64 && !(c.active && !c.we && c.addressed);i++)tick();
            check(!accepting && c.active && !c.we && c.addressed,"swap requires an in-flight miss");
            d.FB_SEL^=1;
        }
        // CPU holds RD through CE_F and FS_CPU_READ. A draw passes through
        // FBDS_READWAIT before using the answer in FBDS_READBACK.
        while(!accepting || (cpu ? !(time&1) : time-t<2)){
            tick();check(time-t<8192,"read timeout",a);
        }
        check(q==want,"stale draw/CPU reply",addr,q,want);
        ++allReplies;
        if(cpu)++s.cpu;else ++s.draw;
        s.latency+=time-t;s.worst=std::max(s.worst,time-t);
        held=q;stable=true;busy=false;
        tick(); // release RD after FS_CPU_READ or issue the subsequent draw write
        if(cpu){d.FBD_RD=0;tick();}
        return want;
    }
    void begin(const char *what){label=what;s={};start=time;launches=0;}
    void end(){
        while(remaining)tick();
        audit();
        auto n=s.draw+s.cpu;
        std::printf("%s,%llu,%llu,%llu,%llu,%llu,%llu,%llu,%llu,%.4f,%llu,%llu,%llu,%llu,%llu,%llu,%llu\n",
            label,U(time-start),U(s.draw),U(s.cpu),U(s.writes),U(s.masked),U(s.erase),U(s.visible),
            U(s.stalls),double(s.latency)/(n?n:1),U(s.worst),U(s.reads),U(s.words),U(s.refresh),
            U(s.wcmd),U(s.wwords),U(s.holes));
        std::fflush(stdout);
    }
    static unsigned long long U(Count n){return n;}
    static Word pattern(unsigned a,unsigned salt){
        return 0x8000 | ((a*31847u ^ a/37 ^ salt*1559u)&32767);
    }
    void swap(){d.FB_SEL^=1;wait(3);check(d.dbg_disp==d.FB_SEL,"swap capture");}
    void pixel(unsigned a, unsigned color) {
        unsigned bg=read(a);
        if(bg&0x8000){
            unsigned rgb=0x8000;
            for(int shift : {0,5,10})
                rgb|=((((color>>shift)&31)+((bg>>shift)&31)+1)>>1)<<shift;
            write(a,rgb);
        } else if(!((a ^ (a>>9))&1))write(a,color);
        else wait(2);  // native mesh hole over palette/transparent display
    }
    void raster(bool erase,bool change){
        d.FBV_VB=0;d.FBV_A=255*512;d.FBE_D=0x2415;
        wait(4*DOT);  // start both old fills
        if(change)swap();
        wait(23*DOT);
        remaining=6*LINE;elapsed=0;eraseLine=erase;
    }
    void run(){
        std::puts("case,sys_clocks,draw_reads,cpu_reads,writes,masked,erases,display_checks,admission_wait,mean_reply,max_reply,read_commands,read_words,refresh_waits,write_commands,write_words,disabled_words");
        reset();
        begin("seed");
        for(int b=0;b<2;b++){
            for(unsigned a=0;a<512*10;a++)write(a,pattern(a,b));
            for(unsigned a=F-96;a<F;a++)write(a,pattern(a,b+3));
            swap();
        }
        end();
        begin("dense_rgb");
        for(unsigned pass=0;pass<2;pass++)
            for(unsigned y=0;y<4;y++)
                for(unsigned x=0;x<WIDTH;x++)pixel(y*512+x,pattern(x,y+pass+11));
        end();
        begin("reverse_rgb");
        for(unsigned y=0;y<4;y++)
            for(unsigned x=WIDTH;x--;)pixel(y*512+x,pattern(x,y+71));
        end();
        begin("sparse_rgb");
        for(unsigned i=0;i<1408;i++){
            unsigned a=(i*97+7)&2047;
            pixel(a,pattern(a,i));
        }
        end();
        begin("mesh_holes");
        for(unsigned y=0;y<3;y++)
            for(unsigned x=0;x<WIDTH;x++)pixel((y+21)*512+x,pattern(x,y+80));
        check(s.writes*2==s.draw,"mesh coverage");
        end();
        begin("cpu_linear");
        for(unsigned i=0;i<1536;i++)read(i,true);
        end();
        begin("cpu_scattered");
        for(unsigned i=0;i<1536;i++)read((1631*i)&4095,true);
        end();
        begin("masked_neighbors");
        for(unsigned block=0;block<24;block++){
            unsigned base=block*32;
            for(unsigned i=0;i<32;i++){
                unsigned a=base+i,b=base+(i^1),be=(i&1)+1;
                read(a); // fill, then overwrite one or both bytes in the same line
                write(b,pattern(i,i+17),be);
                read(a,true);read(b);
                write(b,Word(~pattern(i,block)),3^be);
                write(b,pattern(i+29,block),be);
                read(b,true);read(a);
            }
        }
        end();
        begin("boundaries");
        for(unsigned base : {0u,32u,480u,512u,65504u,65536u,F-32}){
            for(unsigned n=0;n<32;n++){
                unsigned a=base+((27*n+31)&31);
                write(a,pattern(a,a+19));read(a,n&1);
                read((a+1)&(F-1));read((a-1)&(F-1));
            }
        }
        end();
        begin("masked_bursts");
        for(unsigned block=0;block<32;block++){
            unsigned base=512*12+32*block;
            for(unsigned i=0;i<32;i++)write(base+i,pattern(i,block+87));
            for(unsigned i=0;i<16;i++){
                unsigned a=base+((10*i+6)&31);
                write(a,pattern(i,71),1+i%2);
                if(i%3==0)write(a,pattern(i,36),2-i%2);
            }
            for(unsigned i=0;i<32;i++)read(base+i);
        }
        check(s.holes>0,"no disabled words in merged bursts");
        end();
        begin("pressure");
        d.dbg_gap2=1;d.dbg_wcoff=1;wait(3);
        for(unsigned i=0;i<1792;i++){
            unsigned a=(i*131u+7)&(F-1);
            write(a,pattern(a,i),1+i%3);
            if((i&31)==31)read(a,true);
        }
        check(s.stalls!=0,"no queue pressure");
        end();
        d.dbg_gap2=0;d.dbg_wcoff=0;wait(3);
        begin("vblank_erase");
        d.FBE_D=0x5177;
        for(unsigned i=0;i<1024;i++){
            d.FBV_A=512*6+i;d.FBE_WE=1;tick();d.FBE_WE=0;tick();
        }
        swap();
        for(unsigned i=0;i<1024;i++)read(512*6+i,i%5==1);
        end();
        begin("display_swap");
        raster(true,true);
        for(unsigned i=0;i<384;i++){
            pixel((i*5)&2047,pattern(i,71));
            if((i&7)==2)read(i,true);
        }
        end();
        begin("display_pressure");
        raster(false,false);
        d.dbg_gap2=1;d.dbg_wcoff=1;
        for(unsigned i=0;i<1140;i++)write((83*i)&4095,pattern(i,83),1+i%3);
        check(s.stalls!=0,"no concurrent queue pressure");
        end();
        d.dbg_gap2=0;d.dbg_wcoff=0;
        begin("display_other");
        raster(false,true);
        for(unsigned i=0;i<6*WIDTH;i++)read(512*(i/WIDTH)+i%WIDTH,i%5==0);
        end();
        begin("pending_swap");
        for(unsigned i=0;i<48;i++){
            unsigned a=512*8+17*i; // force a miss even with 16-word lines
            read(a,i%2,true);
            read(a); // same address, opposite framebuffer
            write(a,pattern(a,102+i),i%2+1);
            swap();read(a,true);
        }
        end();
        begin("layout_reset");
        for(unsigned layout : {1u,2u,3u,0u}){
            audit();d.dbg_layout=layout;wait(3);
            for(unsigned b=0;b<2;b++){
                read(17);read(21,true);
                write(17,pattern(layout,b+82));
                write(21,pattern(b,layout+61),b+1);
                read(17,true);read(21);
                d.dbg_crst=1;wait(4);d.dbg_crst=0;
                read(17);read(21,true);
                swap();
            }
            read(17);
        }
        end();
        begin("power_again");
        write(F-7,0x7e11);read(F-7);write(1001,0xd91c);
        permit();
        busy=true;d.FBD_A=1001;d.FBD_RD=1;tick();d.FBD_RD=0;
        for(int i=0;i<64 && !(c.active && !c.we && c.addressed);i++)tick();
        check(c.active && !c.we && c.addressed,"no pending read on reset");
        reset();
        for(unsigned a : {0u,17u,1001u,F-7,F-1})read(a,true);
        swap();
        for(unsigned a : {0u,17u,1001u,F-7,F-1})read(a);
        end();
        check(allDisplays==3*6*WIDTH*DOT,"display coverage");
        std::fprintf(stderr,"PASS %llu completed draw/CPU reads, %llu active display checks, %llu full %u-word audits, %u power clears, 1 deliberately cancelled read\n",
            U(allReplies),U(allDisplays),U(checks),TOTAL,resets);
    }
};
int main() {
    Simulation x;
    try{x.run();x.d.final();return 0;}
    catch(const std::exception &){return 1;}
}
