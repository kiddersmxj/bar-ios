#!/bin/bash
# macOS Mesa: meson setup (mesa-setup.sh) once, then compile and install to $B/mesa.
. "$(dirname "$0")/env.sh"
cd "$B"
export PATH=$B/mesa-venv/bin:$PATH:/opt/homebrew/opt/llvm/bin
[ -f mesa-build/build.ninja ] || wrap mesa-compile-batch ./scripts/mesa-setup.sh > mesa-setup.log 2>&1 || { echo "[batches] mesa setup failed"; tail -30 mesa-setup.log; exit 1; }
exec ./scripts/ninja-batches mesa-compile-batch mesa-build install
