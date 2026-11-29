#!/bin/bash
# Configure, then build and install both engines in leased batches.
cd ~/build/bar
./scripts/engine-configure.sh > recoil-build/configure.log 2>&1 || { echo "[batches] configure failed"; exit 1; }
exec ./scripts/ninja-batches engine-compile-batch recoil-build install-spring-headless engine-legacy "$@"
