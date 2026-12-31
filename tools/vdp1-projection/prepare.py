# SPDX-License-Identifier: GPL-3.0-only
from pathlib import Path
import sys
from connect import once, build
import scene

source = Path(sys.argv[1])
reference = Path(sys.argv[2])
experiment = {'original': False, 'project': True}[sys.argv[3]]
version = build(source, experiment)
test = (reference / 'test.sv').read_text()
if version == 'standard':
    test = once(test, '.TRANSPARENCY(TRANSPARENCY),', '')
    test = once(test, '.DIRECT_RGB(DIRECT_RGB), ', '')
    test = once(test, '.VOUT_HIGH(VOUT_HIGH),', '')
    test = once(test, '    VDP1 vdp(', '    assign VOUT_HIGH = vdp.TVMR.TVM==1;\n    VDP1 vdp(')
    test = once(test, '.mesh_fetch(fetch && &TRANSPARENCY),', '')
test = once(
    test,
    'module draw(',
    '''module draw(
    input wire [1:0] mode,
    output wire on, accepted, waiting, terminating, held,
    output wire [12:0] owner,
    output wire [7:0] source_y,
    output wire [13:0] source_offset,''',
)
test = once(
    test,
    '    VDP1 vdp(',
    '''    assign on=vdp.p_active;
    assign accepted=vdp.p_observe;
    assign waiting=vdp.p_stall;
    assign owner=vdp.p_write_number;
    assign terminating=vdp.DRAW_TERMINATE;
    assign held=vdp.p_active && vdp.p_ready;
    assign source_y=vdp.TEXT_Y;
    assign source_offset=vdp.SPR_OFFSY;
    VDP1 vdp('''
    + ('\n        .PROJECT_ROWS(mode),' if experiment else ''),
)
if not experiment:
    test = once(test, 'vdp.p_active && vdp.p_ready;', "1'b0;")
Path('test.sv').write_text(test)
drive = (reference / 'drive.cpp').read_text()
drive = once(
    drive,
    '    auto vram = flash(high ? "scene1.bin" : "scene0.bin");',
    '''    auto vram = flash((std::string(title)+".bin").c_str());
    FILE *trace=std::fopen((std::string(title)+".txt").c_str(),"w");
    require(trace,"trace open");
    unsigned extra=0, cut=0, stops=0;
    const bool restart=std::string(title).find("restart-")==0;
    if(restart)vram=flash("far-0.bin");''',
)
drive = once(
    drive,
    '        d.VRAM_Q = vram[d.VRAM_A];',
    r'''        if(restart) {
            if(writes==8 && !cut)cut=((sys+15)&~15u)+8;
            if(sys==4096){
                require(stops==1 && !d.on && !irq && writes>0 && writes<70,"terminate before restart");
                vram=flash((std::string(title)+".bin").c_str());
                std::fprintf(trace,"CUT %u %u\n",writes,cut);
            }
            unsigned pos=sys<4096 ? sys-cut : sys-4104;
            if(cut && pos<6){
                d.CS_N=0;
                d.DI=pos<2 ? 0x0800 : pos<4 ? (sys<4096 ? 0x8006 : 0x8002) : (sys<4096 ? 2 : 1);
                if(pos>=4)d.AD_N=d.DTEN_N=0;
                if(pos==4)d.REQ_N=0;
            }
        }
        d.VRAM_Q = vram[d.VRAM_A];''',
)
drive = once(
    drive,
    '        tick(d);\n        require(!d.VRAM_WE,',
    '''        if(d.terminating){
            require(restart && cut && bool(d.held)==(d.mode==3),"cancel held row");
            stops++;
        }
        bool record=d.accepted, active=d.on;
        extra+=d.waiting;
        tick(d);
        if(record) std::fprintf(trace,"ROW %u %u %u\\n",active,unsigned(d.source_y),unsigned(d.source_offset));
        require(!d.VRAM_WE,''',
)
drive = once(
    drive,
    '                ++writes;',
    '''                std::fprintf(trace,"PIX %u %u %u\\n",unsigned(d.FBD_A),unsigned(d.FBD_D),unsigned(d.owner));
                ++writes;''',
)
drive = once(
    drive,
    '    require(reads == planned, "read count");',
    '''    std::fprintf(trace,"END %u %u\\n",irq,extra);
    require(!std::fclose(trace),"trace close");
    require(reads == 0, "read count");''',
)
base, main = drive.split('int main(int argc, char **argv) {')
init = '    Vdraw d;' + main.split('    Vdraw d;')[1].split('    std::puts("scene,')[0]
# Use a new VDP1, PSRAM, queue state and clock phase for every run.
drive = (
    base
    + '''static void trial(const char* file, int mode, bool competing) {
    fb.fill(0);
'''
    + init
    + '''    d.mode=mode;
    render(d,file,0,true,false,true,false,competing);
    d.final();
}
int main(int argc,char**argv){
    Verilated::commandArgs(argc,argv);
    std::puts("scene,cycles,stall,reads,writes,bursts,words,out_bursts,out_words,display,flags,sequence");
'''
    + scene.write(experiment)
    + '\n    return 0;\n}\n'
)
Path('drive.cpp').write_text(drive)
