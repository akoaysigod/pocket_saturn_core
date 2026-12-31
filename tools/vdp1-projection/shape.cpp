// SPDX-License-Identifier: GPL-3.0-only
// Check classification and area sums independently from line rendering.
#include "Vrow_shape.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdlib>
#include <cstdio>
using std::abs;
struct XY{int x,y;};
using Quad=std::array<XY,4>;
static XY sub(XY x,XY y){return {x.x-y.x,x.y-y.y};}
static int mag(XY x){return std::max(abs(x.x),abs(x.y));}
static int cross(XY a,XY b){return a.x*b.y-b.x*a.y;}
static unsigned state=0x27a861b3,iterations,hits,pauses,kills,observed[4];
static unsigned draw(){
    state^=state<<13;state^=state>>17;state^=state<<5;
    return state;
}
static int rnd(int r){return int(draw()%(2*r+1))-r;}
static void step(Vrow_shape &q){
    q.clk=1;q.eval();q.clk=0;q.eval();
}
static void check(Vrow_shape &q,Quad p,int mode,bool allow,bool opaque,int stop=-1){
    auto [a,b,c,d]=p;
    XY u=sub(b,a),v=sub(c,d),l=sub(d,a),r=sub(c,b);
    int n=std::max(mag(l),mag(r));
    int ta=cross(u,r),tb=cross(v,r),tc=cross(v,l),td=cross(u,l);
    XY sum{c.x+d.x-a.x-b.x,c.y+d.y-a.y-b.y};
    int x=abs(cross(u,sum)),y=abs(cross(v,sum));
    int lo=std::min(x,y),hi=std::max(x,y);
    bool convex=std::min({ta,tb,tc,td})>0||std::max({ta,tb,tc,td})<0;
    bool valid=allow && mode!=0 && (mode!=3||opaque) && (mode!=1||(!u.y&&!v.y&&abs(l.y)==n))
        && std::max({mag(a),mag(b),mag(c),mag(d)})<=1023
        && 8<=n && n<=511 && std::min(mag(u),mag(v))>=8 && std::max(mag(u),mag(v))<=511
        && convex && 5*lo<=4*hi && hi<=4*lo && stop<0;
    q.ax=a.x&8191;q.ay=a.y&8191;q.bx=b.x&8191;q.by=b.y&8191;
    q.cx=c.x&8191;q.cy=c.y&8191;q.dx=d.x&8191;q.dy=d.y&8191;
    q.intervals=n;q.candidate=allow;q.opaque=opaque;q.mode=mode;
    q.prepare=0;q.measuring=0;q.ce=1;q.kill=0;
    q.capture_left=1;q.capture_right=0;q.edge_x=l.x&8191;q.edge_y=l.y&8191;step(q);
    q.mode=mode^3;q.opaque=!opaque;
    q.capture_left=0;q.capture_right=1;q.edge_x=r.x&8191;q.edge_y=r.y&8191;step(q);
    q.capture_right=0;q.prepare=1;q.edge_x=u.x&8191;q.edge_y=u.y&8191;
    step(q);
    if((iterations%31)==0)step(q);
    q.prepare=0;q.measuring=1;
    q.mode=mode^3;q.candidate=!allow;q.opaque=!opaque;
    q.ax=0;q.ay=0;q.bx=511;q.by=1024;q.cx=2047;q.cy=15;q.dx=8;q.dy=511;
    for(int i=0;i<=12;i++){
        while(!(draw()&3)) {
            q.ce=0;step(q);pauses++;
        }
        q.kill=i==stop;q.ce=i!=stop||(draw()&1);
        if(i<5 && q.qualified)std::exit(4);
        step(q);
        if(i>=4 && stop<0 && bool(q.qualified)!=valid)
            std::exit(5);
    }
    if(bool(q.qualified)!=valid || (valid&&(int(q.top_span)!=x||int(q.bottom_span)!=y))){
        std::fprintf(stderr,"FAIL %u mode=%d stop=%d expected=%d %d:%d got=%u %u:%u\n",
            iterations,mode,stop,valid,x,y,q.qualified,q.top_span,q.bottom_span);
        std::exit(2);
    }
    iterations++;kills+=stop>=0;hits+=valid;observed[mode]+=valid;
}
static void broken_setup(Vrow_shape &q) {
    // Start with a known-good 32-to-64 horizontal trapezoid each time.
    // The next setup must never accept stale corners from this one.
    for(int test=0; test<10; ++test){
        for(int k=0;k<2;++k){
            q.kill=0;q.ce=1;q.measuring=q.prepare=0;
            q.mode=1;q.opaque=1;q.candidate=1;q.intervals=32;
            q.ax=q.ay=q.by=q.dx=0;q.bx=32;q.cy=q.dy=32;q.cx=64;
            q.capture_left=1;q.capture_right=0;q.edge_x=0;q.edge_y=32;
            if(!k || test!=0)step(q);
            q.capture_left=0;q.capture_right=1;q.edge_x=32;
            if(!k || test!=1)step(q);
            q.capture_right=0;q.prepare=1;q.edge_y=0;
            if(!k || test!=2)step(q);
            q.prepare=0;q.measuring=1;
            for(int i=0;i<13;i++){
                q.kill=k && test>=8 && test-8==i;
                q.ce=!k || test<3 || test>7 || i<test-3;
                step(q);
                if(bool(q.qualified)!=(!k && i>=4))std::exit(6);
            }
        }
    }
}
int main(){
    Vrow_shape q;
    q.reset_n=0;step(q);if(q.qualified)return 1;q.reset_n=1;
    broken_setup(q);
    for(int x: {-1024,-1023,-511,-1,0,511,1023,1024})
    for(int a: {7,8,9,19,20,32,127,128,408,409,510,511,512})
    for(int b: {7,8,10,19,20,25,32,40,128,160,510,511,512})
    for(int y: {-512,-511,-8,-7,0,7,8,511,512})
    for(int mode=0;mode<4;mode++){
        int dir=x>0?-1:1;
        Quad p={{{x,0},{x+a*dir,0},{x+b*dir,y},{x,y}}};
        check(q,p,mode,true,true);
    }
    // Include long and narrow one-line-per-Y trapezoids, both windings.
    // Random skewed quads almost never have two horizontal edges.
    for(int i=0;i<5000;i++){
        int x=rnd(460),y=rnd(460),a=8+draw()%247,b=2*a;
        if(i&1)std::swap(a,b);
        if(i&2){a=-a;b=-b;}
        int h=(i&4)?-511:511;
        int shift=rnd(40);
        Quad p={{{x,y},{x+a,y},{x+b+shift,y+h},{x+shift,y+h}}};
        check(q,p,1,true,i&8);
    }
    for(int i=0;i<200000;i++){
        Quad p;
        for(auto &v:p)v={rnd(275),rnd(245)};
        if(i&1){
            int a=8+(draw()%390),b=8+(draw()%390);
            int y=rnd(510),delta=rnd(130);
            p={{{0,0},{a,rnd(80)},{b+delta,y+rnd(80)},{delta,y}}};
        }
        int mode=draw()&3;
        bool allow=draw()%11!=0,opaque=draw()&1;
        int stop=draw()%9!=0?-1:int(draw()%13);
        check(q,p,mode,allow,opaque,stop);
    }
    if(observed[0]!=0||observed[1]<1000||observed[2]<5000||observed[3]<1000||kills<1000){
        std::fprintf(stderr,"Coverage %u %u %u %u aborts %u\n",observed[0],observed[1],observed[2],observed[3],kills);
        return 3;
    }
    std::printf("PASS %u commands %u eligible (%u, %u, %u) %u clock stops %u aborts\n",iterations,hits,observed[1],observed[2],observed[3],pauses,kills);
}
