// SPDX-License-Identifier: GPL-3.0-only
// A row retires only with reset_n && ce && !kill && !load && ready && take.
// Integrating VDP1 uses disjoint load/take states and higher-priority
// reset, frame restart and drawing termination.
#include "Vrow_walk.h"
#include <cstdio>
#include <cstdlib>
static unsigned tests,held,search,stops,loaded,restarted;
static void verify(bool ok,int line) {
    if(!ok) { std::fprintf(stderr,"failure %u line %d\n", tests, line);std::exit(1); }
}
#define CHECK(x) verify(x,__LINE__)
static void tick(Vrow_walk &d){
    d.clk=1;d.eval();d.clk=0;d.eval();
}
static void start(Vrow_walk &d) {
    d.reset_n=1;d.ce=1;d.kill=0;d.load=1;d.eligible=1;d.take=1;d.last=1;
    d.top_span=9;d.bottom_span=36;d.intervals=8;d.texture_last=254;
    d.stride=63;d.flip=1;d.first_offset=254*63;
    tick(d);
    CHECK(d.active && d.ready && !d.row_index && d.offset==254*63);
    d.load=0;d.last=0;
}
static void replacement(Vrow_walk &d){
    d.top_span=13;d.bottom_span=8;d.intervals=12;d.texture_last=21;
    d.stride=7;d.flip=0;d.first_offset=0;
}
static void finish(Vrow_walk &d){
    d.ce=d.take=1;d.kill=d.load=0;
    for(int i=0;i<=12;i++){
        int wait=0;
        while(!d.ready){CHECK(++wait<=30 && d.active);tick(d);}
        d.last=i==12;
        const int den=(12-i)*13+i*8;
        const int row=(2*i*8*21+den)/(2*den);
        CHECK(d.active && d.row_index==row && d.offset==row*7);
        tick(d);
    }
    CHECK(!d.active&&!d.ready);
    restarted++;
}
int main(){
    Vrow_walk q;
    q.clk=0;q.reset_n=0;q.eval();tick(q);CHECK(!q.active&&!q.ready);
    for(unsigned at=0;at<=105;at++) for(unsigned bits=0;bits<128;bits++){
        start(q);
        if(at){
            tick(q);q.take=0;
            for(unsigned count=1;count<at;count++)tick(q);
        }
        bool ready=q.ready;unsigned y=q.row_index,o=q.offset;
        if(ready) held++;else search++;
        replacement(q);
        q.take=bits&1;q.last=bool(bits&2);q.eligible=bool(bits&4);
        q.load=bool(bits&8);q.ce=bool(bits&16);q.kill=bool(bits&32);
        q.reset_n=!(bits&64);
        bool cancel=!q.reset_n||q.kill;
        if(!q.reset_n){
            q.eval();
            CHECK(!q.active&&!q.ready);
        }
        tick(q);
        if(cancel){
            CHECK(!q.active&&!q.ready);
            stops++;
        } else if(!q.ce || (!q.load&&ready&&!q.take)){
            CHECK(q.active && q.ready==ready && q.row_index==y && q.offset==o);
        } else if(q.load){
            CHECK(q.active==q.eligible && q.ready==q.eligible);
            if(q.eligible){CHECK(!q.row_index&&!q.offset);loaded++;}
        } else if(ready && q.take && q.last)CHECK(!q.active&&!q.ready);
        // Every partial state must allow a new load, even without
        // waiting for the previous candidate calculations to retire.
        q.reset_n=q.ce=q.take=q.load=q.eligible=1;q.kill=0;
        tick(q);finish(q);
        tests++;
    }
    CHECK(held&&search&&stops&&loaded&&restarted==tests);
    std::printf("PASS %u control combinations, %u held, %u searching, %u reset/kill, %u reload, %u full restarts\n",
                tests,held,search,stops,loaded,restarted);
}
