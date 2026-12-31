// SPDX-License-Identifier: GPL-3.0-only
#include "Vrow_walk.h"
#include <cstdint>
#include <cstdlib>
#include <cstdio>
#include <algorithm>
#include <array>

static unsigned state=0xb3c81707;
static unsigned draw() {
    state ^= state<<13;
    state ^= state>>17;
    state ^= state<<5;
    return state;
}
static unsigned cycles, cases, samples, stalled, holds, stopped, disabled, ties, longest;
static void step(Vrow_walk& d) {
    d.clk=1; d.eval(); d.clk=0; d.eval(); cycles++;
}
static void expect(bool ok,const char* msg) {
    if (!ok) {
        std::fprintf(stderr,"FAIL quad %u sample %u step %u %s\n",cases,samples,cycles,msg);
        std::exit(2);
    }
}
static void run(Vrow_walk& d, unsigned a, unsigned b,unsigned n,unsigned m,unsigned stride, bool rev, int abortat=-1,int enabled=1) {
    d.load=1;d.eligible=enabled;d.take=0;d.ce=1;d.kill=0;
    d.top_span=a;d.bottom_span=b;d.intervals=n;d.texture_last=m;d.stride=stride;d.flip=rev;
    d.first_offset=rev?m*stride:0;
    step(d); d.load=0; cases++;
    if(!enabled) {
        expect(!d.active && !d.ready,"unqualified load");disabled++;
        return;
    }
    // Setup operands need not stay stable, including the direction.
    d.top_span=9;d.bottom_span=8;d.intervals=22;d.texture_last=233;d.stride=31;d.flip=!rev;
    d.first_offset=42;
    for(unsigned i=0;i<=n;i++) {
        unsigned loops=0;
        for(;;){
            expect(d.active,"inactive");
            expect(++loops<370,"no forward progress");
            d.ce=bool(draw()&15u);
            d.last=i==n;
            d.take=(draw()&7u)!=0;
            unsigned row=d.row_index,off=d.offset,oldready=d.ready;
            if(i==unsigned(abortat)) {
                d.ce=0;d.kill=1;d.load=1;d.eligible=1;
                step(d);expect(!d.active && !d.ready,"kill while stopped");stopped++;return;
            }
            bool fire=d.ready&&d.take&&d.ce;
            if(fire){
                // Independent exact division, ties towards D-C before texture flip.
                uint64_t num=uint64_t(i)*b*m,den=(n-i)*a+i*b;
                unsigned target=(num*2+den)/(den*2);
                ties+=2*(num%den)==den;
                expect(row==target,"row");
                expect(off==(rev?m-target:target)*stride,"offset");
                samples++;
            }
            step(d);
            if(!d.ce || (oldready&&!d.take)){
                stalled+=!d.ce;
                holds+=oldready&&!d.take;
                expect(row==d.row_index&&off==d.offset&&oldready==d.ready,"hold");
            }
            if(fire) break;
        }
        longest=std::max(longest,loops);
    }
    expect(!d.active&&!d.ready,"last");
}
int main(){
    Vrow_walk d;
    d.reset_n=0;step(d);expect(!d.active&&!d.ready,"reset"); d.reset_n=1;
    for(unsigned a: {8,9,511,512,65535,65536,130816,524287,524288,1044484,1048575})
    for(unsigned b: {8,9,511,512,65535,65536,130816,524287,524288,1044484,1048575})
    for(unsigned n: {8,9,15,31,64,128,255,510,511})
    for(unsigned m: {7,8,15,16,31,63,127,253,254})
    for(unsigned flip: {0,1}) {
        run(d,a,b,n,m,flip?63:1,flip);
    }
    for(unsigned j=0;j<65536;j++){
        unsigned a=1+draw()%1048575, b=1+draw()%1048575, n=8+draw()%504, m=7+draw()%248;
        run(d,a,b,n,m,1+draw()%63,j&1,(j%37)?-1:int(draw()%(n+1)),j%19!=0);
    }
    std::printf("PASS %u quads %u rows %u ties %u CE stalls %u holds %u stops %u bypass %u max clocks %u total\n",cases,samples,ties,stalled,holds,stopped,disabled,longest,cycles);
}
