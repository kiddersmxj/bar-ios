// Haptics for Spring.TouchHaptic (patches/recoil/touch-haptic-0001). The engine
// holds an empty weak bar_haptic; this strong one replaces it at link time.
// The engine calls it on its own thread; the generators run on the main thread.
#import <UIKit/UIKit.h>
#import <stdatomic.h>
#import <time.h>

// Kinds, in the engine's order.
enum { BAR_HAPTIC_LIGHT, BAR_HAPTIC_MEDIUM, BAR_HAPTIC_HEAVY,
       BAR_HAPTIC_SUCCESS, BAR_HAPTIC_WARNING, BAR_HAPTIC_SELECT, BAR_HAPTIC_KINDS };

// At most 20 a second: anything closer than this to the last one is dropped.
static const uint64_t kMinGapNs = 50 * 1000 * 1000;
static _Atomic uint64_t lastNs;

static UIImpactFeedbackGenerator *impacts[3];
static UINotificationFeedbackGenerator *notifier;
static UISelectionFeedbackGenerator *selector;

// Main thread only.
static void makeGenerators(void) {
    if (notifier != nil) return;
    impacts[0] = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    impacts[1] = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    impacts[2] = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy];
    notifier = [[UINotificationFeedbackGenerator alloc] init];
    selector = [[UISelectionFeedbackGenerator alloc] init];
    // A prepared generator plays without the first-use delay; it stays ready for a
    // few seconds, so each one is prepared again after it plays.
    for (int i = 0; i < 3; i++) [impacts[i] prepare];
    [notifier prepare];
    [selector prepare];
}

// Made at launch, once the main run loop turns, so the first tap is not late.
__attribute__((constructor)) static void barHapticsInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ makeGenerators(); });
}

void bar_haptic(int kind) {
    if (kind < 0 || kind >= BAR_HAPTIC_KINDS) kind = BAR_HAPTIC_LIGHT;

    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    uint64_t last = atomic_load(&lastNs);
    if (now - last < kMinGapNs) return;
    if (!atomic_compare_exchange_strong(&lastNs, &last, now)) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        makeGenerators();
        switch (kind) {
        case BAR_HAPTIC_SUCCESS:
            [notifier notificationOccurred:UINotificationFeedbackTypeSuccess];
            [notifier prepare];
            break;
        case BAR_HAPTIC_WARNING:
            [notifier notificationOccurred:UINotificationFeedbackTypeWarning];
            [notifier prepare];
            break;
        case BAR_HAPTIC_SELECT:
            [selector selectionChanged];
            [selector prepare];
            break;
        default:
            [impacts[kind] impactOccurred];
            [impacts[kind] prepare];
            break;
        }
    });
}
