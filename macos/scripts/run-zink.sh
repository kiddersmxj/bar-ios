#!/bin/bash
# run-zink.sh SCRIPT [SECONDS]: run the graphical engine on zink (KosmicKrisp) through the EGL shim.
B=${BAR_BUILD_ROOT:-$HOME/build/bar}
. $B/scripts/env.sh   # wrap: BAR_WRAP render-test, or directly
cd $B/run
wrap render-test $B/scripts/tlimit ${2:-150} $B/scripts/spring-zink --write-dir $B/data "$1"
