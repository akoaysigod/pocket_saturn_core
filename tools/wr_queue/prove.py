#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Prove equivalence at the actual command RAM write pins of the two RTL files."""
import json
from pathlib import Path
import subprocess


def yosys(stem, script):
    log = Path(stem + ".log")
    with log.open("w") as fd:
        p = subprocess.run(["yosys", "-p", script], stdout=fd, stderr=subprocess.STDOUT)
    if p.returncode:
        raise RuntimeError("\n".join(log.read_text().splitlines()[-20:]))
    return log.read_text()


def extract(kind, aw, cd):
    """Cut the combinational fan-in at identically named inputs and registers."""
    name = f"{kind}{aw}"
    yosys(name, f"""
        read_verilog -sv -D FRESH_WRQ_LENRAM=1 -D FRESH_VBUSY=1 {kind}.sv
        chparam -set AW {aw} -set CD {cd} -set DD 5 wr_queue
        hierarchy -check -top wr_queue
        proc
        opt
        memory_collect
        opt_clean
        check -assert
        write_json {name}.json
    """)
    src = json.loads(Path(name + ".json").read_text())["modules"]["wr_queue"]
    inputs = dict(req_valid=1, req_addr=aw, m_ready=1, mv_r=1, open=1, ccnt=cd+1,
                  ctail=cd+1, o_next=aw, o_len=5, o_lo=5, rst=1)
    ports = {}
    cut = set()
    for key, width in inputs.items():
        bits = src["netnames"][key]["bits"]
        assert len(bits) == width and all(isinstance(b, int) for b in bits)
        assert not cut.intersection(bits)
        cut.update(bits)
        ports[key] = dict(direction="input", bits=bits)

    mem = src["cells"]["amem"]
    assert mem["type"] == "$mem_v2"
    count = 2 if kind == "stock" else 1
    for key, value in dict(WR_PORTS=count, WIDTH=aw+5, ABITS=cd,
                           WR_CLK_ENABLE=(1 << count)-1,
                           WR_CLK_POLARITY=(1 << count)-1).items():
        assert int(mem["parameters"][key], 2) == value, key
    pins = mem["connections"]
    assert pins["WR_CLK"] == src["netnames"]["clk"]["bits"] * count
    ens = []
    for p in range(count):
        enable = pins["WR_EN"][p*(aw+5):(p+1)*(aw+5)]
        assert len(set(enable)) == 1, "unexpected byte enable on amem"
        ens.append(enable[0])
    for signal, bits in dict(en=ens, addr=pins["WR_ADDR"], data=pins["WR_DATA"]).items():
        ports[signal] = dict(direction="output", bits=bits)

    driver = {}
    for cname, cell in src["cells"].items():
        for pin, direction in cell["port_directions"].items():
            if direction == "output":
                for b in cell["connections"][pin]:
                    if isinstance(b, int):
                        assert b not in driver
                        driver[b] = cname
    selected = {}

    def trace(bit):
        if not isinstance(bit, int) or bit in cut:
            return
        key = driver[bit]
        if key in selected:
            return
        cell = src["cells"][key]
        assert cell["type"] in {"$mux", "$pmux", "$logic_and", "$logic_or", "$logic_not",
                                "$reduce_bool", "$reduce_or", "$eq", "$ne", "$add", "$sub",
                                "$and", "$not", "$or"}, (key, cell["type"])
        selected[key] = cell
        for pin, direction in cell["port_directions"].items():
            if direction == "input":
                for b in cell["connections"][pin]:
                    trace(b)

    for port in ports.values():
        if port["direction"] == "output":
            for b in port["bits"]:
                trace(b)
    nets = {k: dict(bits=v["bits"], hide_name=0, attributes={}) for k, v in ports.items()}
    return dict(ports=ports, cells=selected, netnames=nets, attributes={}), inputs


def prove(aw, cd):
    stock, inputs = extract("stock", aw, cd)
    candidate, other = extract("candidate", aw, cd)
    assert inputs == other
    base = f"proof{aw}"
    Path(base+".json").write_text(json.dumps(dict(modules=dict(a=stock, b=candidate))))
    common = ", ".join(f".{name}({name})" for name in inputs)
    portlist = ", ".join(f"input [{width-1}:0] {name}" for name, width in inputs.items())
    # The old code has two mutually exclusive physical write descriptions.
    # Compare the complete data and address of whichever port is enabled.
    w = aw+5
    Path(base+".sv").write_text(f"""module compare({portlist}, output bad);
    wire [1:0] e0;
    wire [{2*cd-1}:0] a0;
    wire [{2*w-1}:0] d0;
    wire e1;
    wire [{cd-1}:0] a1;
    wire [{w-1}:0] d1;
    a original({common}, .en(e0), .addr(a0), .data(d0));
    b proposed({common}, .en(e1), .addr(a1), .data(d1));
    assign bad = (&e0) || (e1 != (|e0)) || (e1 != req_valid)
        || (e0[0] && (a0[{cd-1}:0] != a1 || d0[{w-1}:0] != d1))
        || (e0[1] && (a0[{2*cd-1}:{cd}] != a1 || d0[{2*w-1}:{w}] != d1))
        || (e1 && d1[{aw-1}:5] != req_addr[{aw-1}:5]);
endmodule
""")
    log = yosys(base, f"""
        read_json {base}.json
        read_verilog -sv {base}.sv
        hierarchy -check -top compare
        flatten
        check -assert
        sat -set-def-inputs -verify -prove bad 0 -show-inputs -show-outputs
    """)
    assert "no model found: SUCCESS" in log
    print(f"PASS SAT AW={aw} CD={cd} DD=5, {sum(inputs.values())} free bits, "
          f"amem 2 exclusive ports to 1, enable, {cd}-bit slot and {w}-bit payload")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("run Python without -O")
    for width, shift in [(18, 2), (19, 3)]:
        prove(width, shift)
