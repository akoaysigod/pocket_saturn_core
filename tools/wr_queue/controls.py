#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Negative controls for the write port proof. Use fresh test-only files."""
import json
from pathlib import Path
from prove import extract, yosys


def main():
    stock = json.loads(Path("proof18.json").read_text())["modules"]["a"]
    good = Path("candidate.sv").read_text()
    faults = [
        ("enable", "if (req_valid)\n\t\t\tamem", "if (req_valid && !rst)\n\t\t\tamem"),
        ("address", "merge ? (ctail[CD-1:0] - 1'b1)", "merge ? (ctail[CD-1:0] - 1'b0)"),
        ("data", "req_addr[AW-1:5], merge ?", "~req_addr[AW-1:5], merge ?"),
    ]
    for pin, pattern, replacement in faults:
        label = "fault_" + pin
        if good.count(pattern) != 1:
            raise ValueError(f"missing control pattern for {pin}")
        Path(label+".sv").write_text(good.replace(pattern, replacement))
        broken, _ = extract(label, 18, 2)
        Path(label+".json").write_text(json.dumps(dict(modules=dict(a=stock, b=broken))))
        log = yosys(label, f"""
            read_json {label}.json
            read_verilog -sv proof18.sv
            hierarchy -check -top compare
            flatten
            check -assert
            sat -set-def-inputs -prove bad 0 -show-inputs -show-outputs
        """)
        if "model found: FAIL" not in log:
            raise ValueError(f"missing counterexample for {pin}")
    print("PASS negative controls, SAT found separate AW=18 enable, address and payload faults")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("run Python without -O")
    main()
