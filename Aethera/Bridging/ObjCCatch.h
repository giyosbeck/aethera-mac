#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs `block` and turns an Objective-C exception into an NSError. Swift can't catch NSException, and one
/// unwinding through Swift frames left the app in a broken state that crashed seconds later (AVAudioEngine's
/// installTap threw "Format mismatch" on Talk, owner 2026-11-15 16:06).
BOOL AetheraCatchException(NS_NOESCAPE void (^block)(void), NSError *_Nullable *_Nullable error);

NS_ASSUME_NONNULL_END
