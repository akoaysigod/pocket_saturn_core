#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Run from a checkout with an unused output path outside the repository.
set -euo pipefail
here=$(cd "$(dirname "$0")"; pwd)
root=$(cd "$here/../.."; pwd)
out=$(realpath -m "${1:?usage: bash test.sh NEW_OUTPUT_DIRECTORY}")
case "$out/" in "$root/"*) echo "Choose an output path outside the checkout" >&2; exit 2;; esac
mkdir "$out"
python3 -B "$here/stage.py" "$root" "$out/core"
python3 -B "$here/settings.py" "$root" "$out/core" "$out/settings"
for name in shape walk abort; do
    bash "$here/$name.sh" "$out/$name"
done
for name in original project; do
    bash "$here/simulate.sh" "$root/src/fpga" "$here/bench" "$out/$name" "$name"
done
python3 -B "$here/check.py" "$out/original" "$out/project" "$out/summary.csv"
(cd "$out/core"; sha256sum --quiet -c inputs.sha256)
printf 'Checked the prepared project. See %s/summary.csv\n' "$out"
