// The engine's entry point. scripts/engine-lib.sh renames the engine's main() to
// this when it packs the build tree into libbar-engine-objs.a. It runs one game and
// returns; it may be called again for the next game (docs/ios-app.md, Playing again).
#ifndef BAR_ENGINE_H
#define BAR_ENGINE_H
int bar_engine_main(int argc, char *argv[]);
#include "BarDisplay.h"
#endif
