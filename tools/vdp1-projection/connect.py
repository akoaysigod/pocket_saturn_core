# SPDX-License-Identifier: GPL-3.0-only
"""Insert the optional walker into a disposable simulation copy of VDP1."""

from pathlib import Path
import hashlib, json, re

here = Path(__file__).resolve().parent
profiles = json.loads((here / 'profiles.json').read_text())


def profile(tree):
    for name, pins in profiles.items():
        if all(hashlib.sha256((tree / key).read_bytes()).hexdigest() == h for key, h in pins.items()):
            return name
    raise ValueError("Unrecognized base sources. See README for supported revisions.")


def once(s, x, y):
    assert s.count(x) == 1, x
    return s.replace(x, y)


def connect(s, experiment, diagnostics=True):
    anchor = '\talways_comb begin\n\t\tbit COL_STEP;'
    if experiment:
        s = once(s, 'module VDP1 (', 'module VDP1 (\n    input [1:0] PROJECT_ROWS,')
        declaration, impl = (here / 'connect.svh').read_text().split('    wire [19:0] p_top,p_bottom;', 1)
        s = once(s, anchor, declaration + anchor)
        point = 'wire [12: 0] NEW_LINE_SY = RIGHT_VERT.Y - LEFT_VERT.Y;'
        s = once(s, point, point + '\n    wire [19:0] p_top,p_bottom;' + impl)
        s = once(
            s,
            '\t\t\tCMDS_ROW_DRAW: begin\n\t\t\t\tif (CMD.CMDCTRL.COMM >= 4\'h4) begin',
            """\t\t\tCMDS_ROW_DRAW: begin
                if (p_active) COL_DRAW_STEP=p_ready;
                else if (CMD.CMDCTRL.COMM >= 4'h4) begin""",
        )
        s = once(
            s,
            'if (TEXT_Y_READ_STEP) begin',
            """if (p_active && p_ready) begin
                        TEXT_Y <= p_row;
                        SPR_OFFSY <= p_offsy;
                    end else if (TEXT_Y_READ_STEP) begin""",
        )
    else:
        s = once(s, anchor, '    wire p_active=0;\n' + anchor)
    if not diagnostics:
        assert experiment
        return s
    # Simulation diagnostics tap the normal row and framebuffer handshakes.
    anchor = '\nendmodule\n'
    pos = s.index(anchor)
    suffix = s[pos + len(anchor) :]
    s = s[: pos + len(anchor)]
    return (
        once(
            s,
            anchor,
            """    wire p_observe=CMD_ST==CMDS_ROW_DRAW && COL_DRAW_STEP && EN && !FRAME_START && !DRAW_TERMINATE;
    wire p_stall=CMD_ST==CMDS_ROW_DRAW && p_active && !COL_DRAW_STEP && EN;
    logic [12:0] p_line_number, p_draw_number, p_write_number;
    always @(posedge CLK) begin
        if (!RST_N || FRAME_START || DRAW_TERMINATE) p_line_number<=0;
        else if (p_observe) p_line_number<=p_line_number+1'b1;
        if (FBD_ST==FBDS_IDLE && !CPU_VRAM_BUSY && (SPR_DATA_READY || CMD.CMDCTRL.COMM>=4'h4) &&
            (CMD_ST==CMDS_NSPR_DRAW || CMD_ST==CMDS_SSPR_DRAW || CMD_ST==CMDS_LINE_DRAW ||
             CMD_ST==CMDS_AA_DRAW || CMD_ST==CMDS_LINE_END)) p_draw_number<=p_line_number;
        p_write_number<=p_draw_number;
    end
"""
            + anchor,
        )
        + suffix
    )


def build(tree, experiment):
    version = profile(tree)
    v = (tree / 'rtl/Saturn/VDP1/VDP1.sv').read_text()
    for name in ("IRQ_N", "VOUTO"):
        v, n = re.subn(r"(\boutput)(\s+(?:\[15:\s*0\]\s+)?" + name + r",)", r"\1 reg\2", v)
        assert n == 1
    Path('VDP1.sv').write_text(connect(v, experiment))
    flags = re.findall(
        r'^set_global_assignment -name VERILOG_MACRO "([^"]+)"', (tree / 'ap_core.qsf').read_text(), re.M
    )
    assert {'FB0_PSRAM=1', 'VDP1_FB_EXT=1', 'FRESH_VCM_PATFIFO=1', 'FRESH_FBQ_RDATA=1'} <= set(flags)
    Path('defines.f').write_text(''.join(f'-D{flag}\n' for flag in flags))
    return version
