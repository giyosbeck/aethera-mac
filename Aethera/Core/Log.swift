import os

/// Unified-log channels. Read with: log show --predicate 'subsystem == "uz.aethera.mac"' --last 10m
/// Never log transcript text or anything typed — only events, ids and timings.
enum Log {
    static let input = Logger(subsystem: "uz.aethera.mac", category: "input")
    static let dictation = Logger(subsystem: "uz.aethera.mac", category: "dictation")
    static let assistant = Logger(subsystem: "uz.aethera.mac", category: "assistant")
    static let app = Logger(subsystem: "uz.aethera.mac", category: "app")
}
