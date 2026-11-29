#!/bin/bash
cd ~/build/bar
export PATH=~/build/bar/mesa-venv/bin:$PATH:/opt/homebrew/opt/llvm/bin
[ -f mesa-build/build.ninja ] || wrap mesa-compile-batch ./scripts/mesa-setup.sh > mesa-setup.log 2>&1 || { echo "[batches] mesa setup failed"; tail -30 mesa-setup.log; exit 1; }
exec ./scripts/ninja-batches mesa-compile-batch mesa-build install
