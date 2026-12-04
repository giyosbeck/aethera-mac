// C APIs used from Swift: sherpa-onnx (wake word + VAD). llama.cpp comes in as the `llama` framework module.
#include "c-api.h"
// onnxruntime (the same dylib sherpa-onnx loads) — Smart Turn end-of-turn model.
#include "onnxruntime_c_api.h"
// tinyasr (Telegram's speech recognition, GPL-3.0, scripts/build-tinyasr.sh) — in every build since 2026-12-04.
#include "tinyasr.h"
// tinylid (Telegram's spoken language identification, scripts/build-tinylid.sh) — picks Uzbek / Russian / English.
#include "tinylid.h"
// Objective-C exceptions (AVAudioEngine) turned into Swift errors.
#import "ObjCCatch.h"
