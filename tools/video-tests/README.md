# Saturn video regressions

Run `tools/video-tests/run.sh` from the repository root. The tests need Bash,
Python 3, Git, Make and a C++17 compiler. They were tested with Icarus Verilog
12 and Verilator 5.054. Git must have commit
`5b10b9187c8c81df6da6cbf4a8159f89550df54e` locally for the original RTL and
menu controls. The runner works offline and needs no games, BIOS or Quartus.

Pass one test name to run a subset, e.g. `tools/video-tests/run.sh origin`.
Set `KEEP=1` to keep logs, generated simulation sources and builds in a
temporary directory.

- `settings` checks menu addresses, defaults, wiring and register writes across
  both clocks against all previous outputs, including multitap.
- `display` compares the original scanout with a seven-clock delay and checks
  overlapping windows against a model using the stock RGB values. It exercises
  low-res smoothing and all 256 four-dot tag patterns for high-res type C
  softening, including mode changes, blanking, weave and bob.
- `color` checks the actual RGB calculation and direct-color gate against
  independent reference arithmetic and sprite decoding.
- `vdp1` runs synthetic command lists, compares control traces with stock and
  checks for stale mesh writes during bursts, frame swaps and format changes.
- `fetch` drives synthetic draw, CPU, display and erase requests through the
  actual queues and PHY. A pin-level model checks every reply and audits both
  memories. The original RTL and the disabled path must reproduce
  [the baseline](fetch/stock.csv), including cycle counts. With read-ahead
  enabled, two runs of 2,816 adjacent and 1,408 scattered read/write pairs
  took 22,754 and 20,125 system clocks, respectively. The original took
  40,236 and 20,119. These include draining and scripted refresh stalls.
- `origin` checks the real VDP2 sprite decode, priority and color pipeline for
  tag alignment with RGB, using synthetic palette and background inputs.

These simulations model memory responses and inject the first VDP1 frame start.
Hardware timing, game compatibility and visual quality still need device testing.

After routing with Quartus, check the full timing report. To check individual
paths, run `quartus_sta -t /absolute/path/to/tools/video-tests/verify_video.tcl`
from `src/fpga` in a copy of the routed project. The script checks both setup
and hold at four operating conditions with the existing constraints.

The five new setting bits must use the two flip-flop stages in `pk_settings`.
Quartus 25.1 inferred `altshift_taps` RAM for part of the wider bank without
`preserve`. In that case the bridge checks cannot find the intended registers.
Check that `pk_settings:iset|altshift_taps:s0` is absent from `ap_core.map.rpt`.
Do not add a timing exception for a RAM input.
