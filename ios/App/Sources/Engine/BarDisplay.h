// The graphical engine's window, GL context and touch input (BarDisplay.m).
// Present only in builds with the graphical engine (BAR_GFX).
#ifndef BAR_DISPLAY_H
#define BAR_DISPLAY_H

// BAR_TOUCH_CANCEL: iOS cancelled the touch (a notification, the home gesture). SDL2
// has no cancel event, so the finger gets a motion with pressure -1 and then its up;
// Touch Input (widgets/touch_input.lua) then drops what the touch was doing.
enum { BAR_TOUCH_DOWN = 0, BAR_TOUCH_MOVE = 1, BAR_TOUCH_UP = 2, BAR_TOUCH_CANCEL = 3 };

/// Before the engine starts, on the main thread: the layer to draw into, its size
/// in points and the screen's native scale.
void bar_display_attach(void *metalLayer, int widthPoints, int heightPoints, double nativeScale);
/// After the engine has returned, on the engine thread: drops the window surface on the
/// layer and this thread's EGL state, so the next game can attach a new layer.
void bar_display_detach(void);
/// One touch, in points in the layer. `key` identifies the finger (the UITouch).
void bar_display_touch(int phase, const void *key, double x, double y, double pressure);
/// Frames presented so far.
int bar_display_frames(void);
/// The app left (0) or came back to (1) the foreground: the engine waits, drawing
/// nothing and loading nothing, until it is back (Recoil ios-0005 and net-0004), as
/// iOS ends an app that draws in the background.
void bar_display_visible(int visible);
/// 0 from didEnterBackground, 1 once the app is active again: while 0, every Vulkan
/// queue submit and present waits (the background GPU gate, BarDisplay.m). Closing
/// waits up to 1 s for a submit already in the driver.
void bar_display_gpu_allowed(int allowed);
/// Asks the engine to quit, as closing its window would (SDL_QUIT). Test runs only.
void bar_display_quit(void);

#endif
