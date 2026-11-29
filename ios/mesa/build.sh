#!/bin/bash
# build.sh dev|sim: compile and install the iOS Mesa build in leased batches.
B=~/build/bar
export PATH=$B/mesa-venv/bin:$B/mesa-hosttools:$PATH
exec $B/scripts/ninja-batches mesa-compile-batch $B/ios-mesa-build-${1:-dev} install
