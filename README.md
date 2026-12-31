# Sega Saturn for the Analogue Pocket

An openFPGA core that plays Sega Saturn games on the Analogue Pocket. It is a port of the MiSTer Saturn core,
[Saturn_MiSTer](https://github.com/MiSTer-devel/Saturn_MiSTer) by Sergiy Dvodnenko (srg320) and contributors,
trimmed to fit the Pocket's Cyclone V FPGA and adapted to the Pocket's memories and the Analogue Pocket Framework.

## Optional video settings

All three settings default to the original behavior. Try one change at a time with **Blurred VDP1 mesh** off.

| Core setting | Effect |
| --- | --- |
| **Low-res smoothing → Interpolate** | Average adjacent source samples on doubled 320/352-wide output. |
| **Transparency → Precise RGB** | Average each pair of direct-color components before truncating. This avoids a one-step brightness loss when both are odd. |
| **Transparency → Mesh over RGB** | Include Precise RGB and blend eligible mesh dots over a valid direct-color framebuffer pixel. |
| **High-res mesh → Soften type C** | On 640/704-wide output, soften repeating A–B–A–B colors when sprite and background alternate as the winning layer. |

The two output filters latch at a field boundary and leave framebuffer data unchanged. The high-resolution
filter is limited to 8-bit VDP1 mode 1 and VDP2 sprite type C with direct color and the sprite window disabled.
For each four-dot match, it averages the last two colors and applies that average to the middle two dots
and the endpoint where the sprite won. Overlapping dots keep the earliest average. It can miss short runs
or affect matching artwork. It cannot recover hidden colors. The video output, including sync and overlays,
has a fixed seven-pixel-clock delay in all settings.

The transparency choices change the VDP1 framebuffer, which games can read. They require 16-bit mode 0,
direct-color sprite types 0–7, two RGB colors and no sprite window or forced MSB. Palette and empty targets
keep their checker coverage. Mesh blending needs extra reads and can slow drawing. Select **Original** if
effects or frame pacing look wrong. See [video tests](tools/video-tests/README.md) for the simulation suite.

With **Mesh over RGB**, consecutive horizontal reads can share a four-word PSRAM burst. A byte or
word write invalidates that word. The draw buffer and CPU share this read-ahead path, even on a
scene without mesh. Sparse reads can take longer. Leaving the mode or switching buffers discards
the saved words. Both other transparency settings use the original single-word draw reads.

## Licenses

This repository is distributed under the GNU General Public License, version 3 or (at your option) any later
version: see `LICENSE`. Files from other projects keep their own notices:

| Path | From | License |
|---|---|---|
| `src/fpga/rtl` | Saturn_MiSTer (commit 9aa9449, 2026-10-19), modified | as upstream (upstream has no license file) |
| `src/fpga/rtl/FX68K` | fx68k by Jorge Cwik, modified | GPL-3.0-or-later |
| `src/fpga/rtl/Saturn/CD/femtorv` | FemtoRV32 by Bruno Levy and Matthias Koch | BSD-3-Clause (`LICENSE` there) |
| `src/fpga/rtl/Saturn/CD/picorv32.v` | PicoRV32 by Claire Xenia Wolf | ISC (in the file) |
| `src/fw/cdb/cdb_hle.c` | Mednafen's CD block emulation (Mednafen Team), adapted | GPL-2.0-or-later |
| `src/fpga/apf` | Analogue Pocket Framework (Analogue); Intel / Altera generated files | as in each file |
| `src/fpga/core/core_top.v`, `core_bridge_cmd.v` | Analogue's openFPGA core template, modified | as the template |
| `src/fpga/core/sound_i2s.sv`, `sync_fifo.sv` | Adam Gastineau | MIT (in the files) |
| `dist/Platforms/_images/saturn.bin`, `dist/Cores/akoaysigod.Saturn/icon.bin` | photo of a Saturn by Evan-Amos, [Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Sega-Saturn-Console-Set-Mk1.jpg), converted with `tools/png2pocket.py` | public domain |
| everything else | this project (akoaysigod) | GPL-3.0-or-later |

Sega Saturn is a trademark of Sega. This project is not affiliated with Sega, Analogue or the MiSTer project.
