// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// The optional sounds of Mic Mute. Tools/make-mic-sounds.py generates the files.
enum MicMuteSound: String, CaseIterable {
    case mute = "mic-mute"
    case unmute = "mic-unmute"
    case modeSwitch = "mic-mode-switch"
    /// The system alert, beside the warning that mute could not be confirmed.
    case unconfirmed

    private static let sounds: [Self: NSSound] = {
        var sounds: [Self: NSSound] = [:]
        for cue in allCases {
            guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav", subdirectory: "Sounds")
            else { continue }
            sounds[cue] = NSSound(contentsOf: url, byReference: false)
        }
        return sounds
    }()

    /// Main thread only.
    static func play(_ cue: Self) {
        guard UserDefaults.standard.bool(forKey: DefaultsKey.micMuteSoundFeedback) else { return }
        guard cue != .unconfirmed else { return NSSound.beep() }
        guard let sound = sounds[cue] else { return }
        // A sound that is still playing refuses to start again.
        sound.stop()
        sound.play()
    }
}

/// Reports the moments when macOS stops delivering the release of a held
/// shortcut: sleep, a locked screen, or another user's session in front.
final class MicMuteHoldInterruption {
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(onInterrupt: @escaping () -> Void) {
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, name) in [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
        ] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                onInterrupt()
            }))
        }
    }

    deinit {
        for (center, token) in observers { center.removeObserver(token) }
    }
}
