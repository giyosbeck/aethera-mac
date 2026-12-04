import AppKit
import SwiftUI

/// Part of `--selftest-notch DIR`: Aethera's character in every mood — in the notch (closed and open), a gallery at
/// each size, and frame strips (several moments per mood and per mood change) so its motion can be judged on paper.
@MainActor
enum AvatarSnapshots {
    static func render(to dir: URL, home: NotchHome, notch: CGSize) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // In the notch. `at` = seconds into the mood (mid-hop, mid-word…); the clock starts just after a blink, so a
        // still frame never catches the eyes shut.
        let now = base.addingTimeInterval(0.6 + Tokens.Avatar.blinkLength + 0.05)
        let cases: [(String, TimeInterval, (NotchModel) -> Void)] = [
            ("a1-closed-idle", 1.0, { _ in }),
            ("a2-closed-sleeping", Tokens.Avatar.sleepAfter + 5, { _ in }),
            ("a3-closed-recording", 0.4, { m in
                m.notes = .init(recording: true, title: "Taking notes", step: "Recording", progress: 0,
                                started: Date.now.addingTimeInterval(-754))
            }),
            ("a4-closed-thinking-research", 0.4, { m in
                m.research = .init(topic: "Bridge II", step: "Reading", progress: 0.42, started: .now)
            }),
            ("a5-closed-happy-peek", 0.22, { m in
                m.showPeek(.init(symbol: "brain", text: "I'll remember: Lola prefers calls after 10", mark: true,
                                 urgency: 2), for: 60)
            }),
            ("a6-open-listening", 0.4, { m in
                m.state = .listening
                m.levels = (0..<24).map { Float(abs(sin(Double($0) / 3))) }
            }),
            ("a7-open-thinking", 0.4, { $0.state = .thinking }),
            ("a8-open-speaking", 0.3, { $0.state = .result("Timer set for 10 minutes.") }),
            ("a9-open-happy-card", 0.22, {
                $0.state = .result("x")
                $0.card = .result(for: .timerSet, spoken: "Timer set for 10 minutes.", facts: "Timer set: 10 minutes.")
            }),
            ("a10-open-error", 0.12, { $0.state = .error("Microphone access is off.") }),
            ("a11-open-error-card", 1.5, {
                $0.state = .result("x")
                $0.card = .result(for: .uiClick, spoken: "I couldn't find a Save button in Finder.",
                                  facts: "Couldn't find Save in Finder.")
            }),
            ("a12-open-confirm-listening", 0.4, {
                $0.state = .listening
                $0.levels = (0..<24).map { Float(abs(sin(Double($0) / 4))) * 0.6 }
                $0.card = .confirm("trash.fill", "Shall I move these 3 files to the Trash?",
                                   items: ["invoice-old.pdf", "invoice-draft.docx"])
            }),
            ("a13-home", 1.0, { $0.home = true }),
            ("a14-no-notch-idle", 1.0, { m in m.hasNotch = false; m.collapsedSize = Tokens.Size.virtualNotch }),
        ]
        for (name, at, setup) in cases {
            let model = NotchModel()
            model.collapsedSize = notch
            setup(model)
            let clock = AvatarClock(now: now.addingTimeInterval(at), moodStart: now)
            guard let png = NotchSnapshots.png(model, home: home, notch: notch, clock: clock) else { continue }
            try? png.write(to: dir.appendingPathComponent("\(name).png"))
        }
        write(gallery(), to: dir.appendingPathComponent("b-gallery.png"))
        for mood in AvatarMood.allCases {
            write(strip(mood: mood), to: dir.appendingPathComponent("c-strip-\(mood).png"))
        }
        let changes: [(AvatarMood, AvatarMood)] = [(.idle, .listening), (.listening, .thinking), (.thinking, .speaking),
                                                    (.speaking, .happy), (.thinking, .error)]
        for (from, to) in changes {
            write(strip(mood: to, from: from, span: Tokens.Avatar.transition),
                  to: dir.appendingPathComponent("d-change-\(from)-\(to).png"))
        }
        write(strip(mood: .idle, fallingAsleep: true, span: Tokens.Avatar.transition),
              to: dir.appendingPathComponent("d-change-idle-sleeping.png"))
        print("avatar snapshots: \(dir.path)")
    }

    /// A clock just before a blink, so the idle strip shows one.
    private static var base: Date {
        let p = Tokens.Avatar.blinkPeriod
        let next = (floor(Date().timeIntervalSinceReferenceDate / p) + 1) * p
        return Date(timeIntervalSinceReferenceDate: next - 0.6)
    }

    private static let sizes: [CGFloat] = [Tokens.Avatar.ear, Tokens.Avatar.inline, 64, Tokens.Avatar.large]

    /// Every mood (rows) at every size (columns), on the notch's black.
    private static func gallery() -> some View {
        let b = base
        return VStack(alignment: .leading, spacing: Tokens.Space.m) {
            ForEach(AvatarMood.allCases, id: \.self) { mood in
                HStack(spacing: Tokens.Space.xl) {
                    Text(verbatim: "\(mood)").font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
                        .frame(width: 70, alignment: .leading)
                    ForEach(sizes, id: \.self) { size in
                        AetheraAvatar(mood: mood, level: 0.6, height: size)
                            .environment(\.avatarClock, AvatarClock(now: b.addingTimeInterval(nice(mood)), moodStart: b))
                    }
                }
            }
        }
        .padding(Tokens.Space.xl)
        .background(Tokens.Color.notch)
    }

    /// A moment that shows the mood well (mid-hop, mid-word, mid-shake); idle avoids the blink.
    private static func nice(_ mood: AvatarMood) -> TimeInterval {
        switch mood {
        case .happy: 0.22
        case .error: 0.12
        case .speaking: 0.3
        default: 1.2
        }
    }

    /// Twelve moments of one mood (or of a change into it) at 64 pt, each with its time, plus the closed notch's size.
    private static func strip(mood: AvatarMood, from: AvatarMood? = nil, fallingAsleep: Bool = false,
                              span: TimeInterval = 1.65) -> some View {
        let b = base
        let times = (0..<12).map { span * Double($0) / 11 }
        return VStack(alignment: .leading, spacing: Tokens.Space.s) {
            ForEach([CGFloat(64), Tokens.Avatar.ear], id: \.self) { size in
                HStack(spacing: Tokens.Space.m) {
                    ForEach(times, id: \.self) { t in
                        VStack(spacing: Tokens.Space.xs) {
                            AetheraAvatar(mood: mood, level: Float(abs(sin(t * 5))), height: size,
                                          sleepsAt: fallingAsleep ? b : nil)
                                .environment(\.avatarClock,
                                             AvatarClock(now: b.addingTimeInterval(t),
                                                         moodStart: fallingAsleep ? b.addingTimeInterval(-10) : b,
                                                         from: from))
                            Text(verbatim: String(format: "%.2fs", t)).font(Tokens.Font.caption)
                                .foregroundStyle(Tokens.Color.textSecondary)
                        }
                        .frame(width: 64)
                    }
                }
            }
        }
        .padding(Tokens.Space.l)
        .background(Tokens.Color.notch)
    }

    private static func write(_ view: some View, to url: URL) {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }
}
