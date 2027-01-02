// SPDX-License-Identifier: GPL-2.0-or-later
// The iOS keyboard for the engine's text input (docs/touch.md, Chat).
//
// The app runs SDL with its dummy video driver (BarDisplay.m), which has no screen
// keyboard and takes no keys from UIKit, so nothing could be typed in a game.
//
// The engine calls bar_keyboard (Recoil touch-v2-0002, Spring.TouchKeyboard) when a
// widget's text line opens or closes; Mobile HUD does that for BAR's chat line. SDL's
// own SDL_StartTextInput is no signal: BAR calls it at load and whenever it likes,
// which on a desktop shows nothing. Show makes a key view on the game view first
// responder, which brings up the keyboard; hide resigns it. What is typed goes to the
// engine as SDL events from the main thread (SDL_PushEvent is thread safe), which the
// engine passes on as it does a desktop keyboard's:
//
//   text          SDL_TEXTINPUT, split at character boundaries to fit the event
//   delete        Backspace, down and up
//   Return        Return, down and up (BAR's chat sends the line and closes it)
//   Tab           Tab, down and up (BAR's chat completes a name or command)
//
// A hardware keyboard types into the same view, and adds Escape and the arrow keys.
// Typed characters are text only, never key presses, so letters do not reach the
// game's key bindings.

#import <Foundation/Foundation.h>

#if BAR_GFX

#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIKit.h>
#include <SDL2/SDL.h>
#include <stdatomic.h>
#include <string.h>

// The layer the engine draws into; its delegate is the game view.
extern CAMetalLayer *bar_display_layer(void);

#define LOG(...) do { fprintf(stderr, "[barkeyboard] " __VA_ARGS__); fputc('\n', stderr); } while (0)

static Uint32 windowID(void)
{
	SDL_Window *w = SDL_GetKeyboardFocus();
	return w ? SDL_GetWindowID(w) : 0;
}

static void pushKey(SDL_Keycode sym, SDL_Scancode scan)
{
	SDL_Event e;
	memset(&e, 0, sizeof(e));
	e.key.timestamp = SDL_GetTicks();
	e.key.windowID = windowID();
	e.key.keysym.sym = sym;
	e.key.keysym.scancode = scan;
	e.type = SDL_KEYDOWN;
	e.key.state = SDL_PRESSED;
	SDL_PushEvent(&e);
	e.type = SDL_KEYUP;
	e.key.state = SDL_RELEASED;
	SDL_PushEvent(&e);
}

static void pushText(NSString *text)
{
	const char *s = text.UTF8String;
	if (!s) return;
	size_t n = strlen(s);
	const size_t room = sizeof(((SDL_TextInputEvent *)0)->text) - 1;
	while (n > 0) {
		size_t k = n < room ? n : room;
		// never split a UTF-8 sequence: back off to the start of the character
		while (k < n && k > 0 && (((unsigned char)s[k]) & 0xC0) == 0x80) k--;
		if (k == 0) break;
		SDL_Event e;
		memset(&e, 0, sizeof(e));
		e.type = SDL_TEXTINPUT;
		e.text.timestamp = SDL_GetTicks();
		e.text.windowID = windowID();
		memcpy(e.text.text, s, k);
		SDL_PushEvent(&e);
		s += k;
		n -= k;
	}
}

// A view that only takes keys. UIKeyInput is enough for the keyboard and for a
// hardware keyboard; it has no marked text, so languages typed through composition
// (Chinese, Japanese) do not work yet.
@interface BarKeyView : UIView <UIKeyInput>
@property (nonatomic) UITextAutocapitalizationType autocapitalizationType;
@property (nonatomic) UITextAutocorrectionType autocorrectionType;
@property (nonatomic) UITextSpellCheckingType spellCheckingType;
@property (nonatomic) UITextSmartQuotesType smartQuotesType;
@property (nonatomic) UITextSmartDashesType smartDashesType;
@property (nonatomic) UITextSmartInsertDeleteType smartInsertDeleteType;
@property (nonatomic) UIKeyboardType keyboardType;
@property (nonatomic) UIKeyboardAppearance keyboardAppearance;
@property (nonatomic) UIReturnKeyType returnKeyType;
@end

@implementation BarKeyView

- (instancetype)initWithFrame:(CGRect)frame
{
	if ((self = [super initWithFrame:frame])) {
		// Chat and slash commands: no capitals, corrections or smart punctuation put in
		// behind the player's back.
		_autocapitalizationType = UITextAutocapitalizationTypeNone;
		_autocorrectionType = UITextAutocorrectionTypeNo;
		_spellCheckingType = UITextSpellCheckingTypeNo;
		_smartQuotesType = UITextSmartQuotesTypeNo;
		_smartDashesType = UITextSmartDashesTypeNo;
		_smartInsertDeleteType = UITextSmartInsertDeleteTypeNo;
		_keyboardType = UIKeyboardTypeDefault;
		_keyboardAppearance = UIKeyboardAppearanceDark;
		_returnKeyType = UIReturnKeySend;
		self.userInteractionEnabled = NO;
		self.alpha = 0;
	}
	return self;
}

- (BOOL)canBecomeFirstResponder { return YES; }
// Always some text, so the delete key stays live and repeats.
- (BOOL)hasText { return YES; }

- (void)insertText:(NSString *)text
{
	// Return and Tab are keys to the engine, everything else is text.
	NSUInteger start = 0;
	for (NSUInteger i = 0; i < text.length; i++) {
		unichar c = [text characterAtIndex:i];
		if (c != '\n' && c != '\r' && c != '\t') continue;
		if (i > start) pushText([text substringWithRange:NSMakeRange(start, i - start)]);
		if (c == '\t') pushKey(SDLK_TAB, SDL_SCANCODE_TAB);
		else pushKey(SDLK_RETURN, SDL_SCANCODE_RETURN);
		start = i + 1;
	}
	if (start < text.length) pushText([text substringFromIndex:start]);
}

- (void)deleteBackward
{
	pushKey(SDLK_BACKSPACE, SDL_SCANCODE_BACKSPACE);
}

// A hardware keyboard's keys that are not text.
- (NSArray<UIKeyCommand *> *)keyCommands
{
	static NSArray<UIKeyCommand *> *commands;
	if (!commands) {
		NSMutableArray *a = [NSMutableArray array];
		for (NSString *input in @[ UIKeyInputEscape, UIKeyInputUpArrow, UIKeyInputDownArrow,
		                           UIKeyInputLeftArrow, UIKeyInputRightArrow ]) {
			UIKeyCommand *k = [UIKeyCommand keyCommandWithInput:input modifierFlags:0 action:@selector(barKey:)];
			k.wantsPriorityOverSystemBehavior = YES;
			[a addObject:k];
		}
		commands = a;
	}
	return commands;
}

- (void)barKey:(UIKeyCommand *)command
{
	NSString *in = command.input;
	if ([in isEqualToString:UIKeyInputEscape]) pushKey(SDLK_ESCAPE, SDL_SCANCODE_ESCAPE);
	else if ([in isEqualToString:UIKeyInputUpArrow]) pushKey(SDLK_UP, SDL_SCANCODE_UP);
	else if ([in isEqualToString:UIKeyInputDownArrow]) pushKey(SDLK_DOWN, SDL_SCANCODE_DOWN);
	else if ([in isEqualToString:UIKeyInputLeftArrow]) pushKey(SDLK_LEFT, SDL_SCANCODE_LEFT);
	else if ([in isEqualToString:UIKeyInputRightArrow]) pushKey(SDLK_RIGHT, SDL_SCANCODE_RIGHT);
}

@end

static BarKeyView *keyView;
// What the engine last asked for; the main thread acts on the last of a burst.
static atomic_int wanted;

// Test hook, as the Simulator's keyboard cannot be driven from a script:
// -BarTestKeyboardText "hello\n|/echo hi\n" types the first piece 1 s after the keyboard
// shows, the next piece the next time it shows, and so on, through the key view as the
// keyboard would. "\n" is Return.
static NSArray<NSString *> *testPieces;
static NSUInteger testNext;

static void typeTestPiece(void)
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSString *t = [[NSUserDefaults standardUserDefaults] stringForKey:@"BarTestKeyboardText"];
		t = [t stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
		testPieces = t.length ? [t componentsSeparatedByString:@"|"] : @[];
	});
	if (testNext >= testPieces.count) return;
	NSString *piece = testPieces[testNext++];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
		if (!keyView.isFirstResponder) return;
		LOG("test: typing %lu characters", (unsigned long)piece.length);
		[keyView insertText:piece];
	});
}

static void apply(void)
{
	const int show = atomic_load(&wanted);
	UIView *host = nil;
	id d = bar_display_layer().delegate;
	if ([d isKindOfClass:[UIView class]]) host = d;
	if (show && host && host.window) {
		if (!keyView) keyView = [[BarKeyView alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
		if (keyView.superview != host) [host addSubview:keyView];
		if (!keyView.isFirstResponder) {
			BOOL ok = [keyView becomeFirstResponder];
			LOG("keyboard %s", ok ? "shown" : "refused");
			if (ok) typeTestPiece();
		}
	} else if (keyView.isFirstResponder) {
		[keyView resignFirstResponder];
		LOG("keyboard hidden");
	}
}

void bar_keyboard(int show)
{
	atomic_store(&wanted, show ? 1 : 0);
	dispatch_async(dispatch_get_main_queue(), ^{ apply(); });
}

#endif
