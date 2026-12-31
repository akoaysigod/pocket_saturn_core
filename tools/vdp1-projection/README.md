# VDP1 perspective experiment

VDP1 draws a distorted sprite by stepping across rows of a texture. On a road
that narrows into the distance, evenly spaced source rows can make lane
markings bunch up near the player. This project uses the shape of the four
screen corners to choose the source row. It keeps VDP1's original scan
lines, horizontal sampling, clipping, framebuffer format and command order.

The generator builds a separate source tree. It leaves the normal project,
the distribution files and the firmware alone. The new **VDP1 perspective**
setting starts at **Off**. The Pocket bridge writes a list value to
`0x80000044`, ID 12. The value crosses with the other settings, passes a
stability check and is sampled at the start of a command's edge setup.

| Choice | Value | When to use it |
| --- | --- | --- |
| Off | 0 | Original row stepping. Use this for accurate playback. |
| Horizontal edges | 1 | Start here. The top and bottom edges must be level and the sides must advance primarily in Y. This can affect color-keyed sprites. |
| Opaque only | 3 | Try this on tilted roads. Requires SPD, so a different source row cannot move a color-key hole. |
| Include keyed | 2 | Broadest coverage. Transparent texels can move, changing both the color and the silhouette. |

The last two options can distort artwork, especially when a game deliberately
warps a sprite or puts several quads side by side. The first option that
accepts a given quad and the broadest option both use the same math. Turning
the feature off takes effect on subsequent commands. Software that depends
on draw timing may behave differently while it is on.

## Which commands change

The circuit considers distorted sprites (command 2 or 3) in 16-bit normal
mode. It requires ECD, color modes 0 through 5 and replace or Gouraud
shading. It skips mesh, MSB-on, half-luminance, shadow and half-transparency.
Native transparency processing is unchanged. This control is independent
of any mesh or smoothing options in a combined build.

A candidate must be a convex quad with four nonzero turns of the same
sign, coordinates within ±1023, texture height of at least eight, nonzero
texture width and bounded edge lengths. The larger absolute component
of AB and DC must be 8 through 511. The larger of the two side lengths
in that metric must also be 8 through 511. The two area weights below
must differ by a factor of 1.25 through 4. Nearly parallel strips with
similar weights and extreme foreshortening use the original path.

## Row calculation

Take the corners in command order A, B, C, D. Write `cross` for the 2D
signed determinant and `length` for the maximum absolute component.

```text
S = C + D - A - B
f = abs(cross(B - A, S))
g = abs(cross(C - D, S))
n = max(length(D - A), length(C - B))
m = texture height - 1
d = (n - i) f + i g
r = floor((2 i g m + d) / (2 d))          for i = 0, ..., n
```

For a level trapezoid the area ratio reduces to the width ratio. The more
general rule uses projected area as a cue. It approximates one texture
coordinate. It cannot recover arbitrary 3D depth, straighten U across a
row, or distinguish deliberate 2D deformation from perspective. It uses
no depth buffer or floating point.

`row_shape.sv` reuses the edge deltas and measures the four signed turns
during setup. `row_walk.sv` starts at row zero and tracks the integer
residual `2 i g m - (2 r + 1) d`. A nonnegative residual advances the row,
with ties rounded toward the next row before vertical flip. The walker
works during the preceding line. If it needs longer, it holds the row
handshake. Its output is stable until consumed and a drawing abort kills
the pending work. The first offset and row stride come from native VDP1.
There is no per-pixel divide or extra texture store.

## Run the tests

Use Bash, Python 3.10 or later with assertions enabled, GNU coreutils,
Verilator 5, a C++17 compiler, GNU Make and Icarus Verilog with `vvp`.
From the repository root, give the test a new output directory outside
the checkout.

```sh
work=$(mktemp -d)
bash tools/vdp1-projection/test.sh "$work/check"
```

The test generates its own commands and textures. It requires no game
data, firmware image, BIOS or FPGA tools. It checks the menu with unrelated
asynchronous writes, deliberately moves the register to ensure the test
fails, compares the setup and row circuits to integer references, and
exercises stalls, aborts and restarts. The connected test drives VDP1
through the external framebuffer and PSRAM controller into a pin model.
It checks every accepted row, qualified pixel write and final framebuffer.
It compares against an unmodified drawing path with the same memory
models. See `summary.csv` in the test directory. A framebuffer comparison
takes place before VDP2 composition.

## Prepare the separate source project

`profiles.json` fingerprints the edited source files on main at
`5b10b91` and the video-option variant from PR #36. An unexpected source
revision stops generation. Review any changed anchors before updating a
fingerprint.

```sh
work=$(mktemp -d)
python3 -B tools/vdp1-projection/stage.py . "$work/project"
(cd "$work/project" && sha256sum --quiet -c inputs.sha256)
```

Use the same firmware inputs and board build procedure as the checkout.
The output includes `src/fpga/ap_core.qpf` and the matching
`dist/Cores/akoaysigod.Saturn/interact.json`. It contains no newly compiled
bitstream. Keep the menu with the corresponding build. Do not install this
menu on the normal core. Verify timing on the complete project for the
chosen seed before trying it on hardware.

With Quartus on PATH, `bash tools/vdp1-projection/fit.sh "$work/fit"`
builds only the two arithmetic blocks with virtual pins for area and
timing experiments. Its results exclude VDP1 integration and the rest of
the console.
