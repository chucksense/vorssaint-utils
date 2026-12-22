// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreAudio
import Foundation

/// The Mic Mute shortcut: what each press and release asks for, then the
/// production service carrying it out against the controlled HAL fixture.
enum MicMuteHotkeyTests {
    static func run(_ suite: TestSuite) {
        runGestures(suite)
        MixerInputVolumeContract.runHotkeyModes(suite)
    }

    static func runGestures(_ suite: TestSuite) {
        for (mode, rest, other) in [(MicMuteHotkeyMode.pushToTalk, true, MicMuteHotkeyMode.pushToMute),
                                    (.pushToMute, false, .pushToTalk)] {
            let name = mode.rawValue
            var gesture = MicMuteHotkeyGesture()
            suite.expect(gesture.press(at: 10, mode: mode) == .setMuted(!rest), "\(name): a press acts at once")
            suite.expect(gesture.press(at: 10.1, mode: mode) == nil && gesture.press(at: 10.3, mode: mode) == nil,
                         "\(name): key repeat during a hold does nothing")
            suite.expect(gesture.release(at: 12, mode: mode) == .setMuted(rest), "\(name): letting go restores the rest state")
            suite.expect(gesture.release(at: 12.1, mode: mode) == nil, "\(name): a release without a press does nothing")

            // The second press starts within the window of nothing but a long hold.
            suite.expect(gesture.press(at: 12.1, mode: mode) == .setMuted(!rest), "\(name): a hold does not begin a double press")
            _ = gesture.release(at: 12.2, mode: mode)
            suite.expect(gesture.press(at: 12.4, mode: mode) == .switchMode(other), "\(name): two quick presses switch modes")
            suite.expect(gesture.release(at: 12.45, mode: other) == nil, "\(name): the switching press has no release action")
            suite.expect(gesture.press(at: 12.5, mode: other) == .setMuted(rest), "\(name): a third press does not switch back")
            _ = gesture.release(at: 12.55, mode: other)
            suite.expect(gesture.press(at: 12.7, mode: other) == .switchMode(mode), "\(name): the next pair switches back")
            _ = gesture.release(at: 12.75, mode: mode)

            _ = gesture.press(at: 20, mode: mode)
            _ = gesture.release(at: 20.1, mode: mode)
            suite.expect(gesture.press(at: 20.4, mode: mode) == .setMuted(!rest), "\(name): a late second press is an ordinary press")
            suite.expect(gesture.cancel(mode: mode) == .setMuted(rest) && !gesture.isHeld,
                         "\(name): an interrupted hold restores the rest state")
            suite.expect(gesture.release(at: 20.6, mode: mode) == nil, "\(name): the late release of an interrupted hold does nothing")
            suite.expect(gesture.cancel(mode: mode) == nil, "\(name): nothing is held, so there is nothing to cancel")
        }
        var gesture = MicMuteHotkeyGesture()
        suite.expect((0..<3).allSatisfy { gesture.press(at: Double($0) * 0.1, mode: .toggle) == .toggle }
                     && gesture.release(at: 0.3, mode: .toggle) == nil,
                     "toggle acts on every press and ignores releases")
    }
}

extension MixerInputVolumeContract {
    static func runHotkeyModes(_ suite: TestSuite) {
        let microphone = HAL.key(10)
        var now: TimeInterval = 100
        func start(_ mode: MicMuteHotkeyMode?, enabled: Bool = true) -> MicMuteService {
            HAL.reset()
            HAL.levels[microphone] = 0.5
            QuickToolHotkey.refusesRegistration = false
            NotchService.shared.showsMicrophone = false
            UserDefaults.standard.set(enabled, forKey: DefaultsKey.micMuteShortcutEnabled)
            if let mode { UserDefaults.standard.set(mode.rawValue, forKey: DefaultsKey.micMuteHotkeyMode) }
            now += 10
            let service = MicMuteService(uptime: { now })
            MicMuteService.shared = service
            clearFeedback()
            service.syncWithPreferences()
            DispatchQueue.drain()
            return service
        }
        func clearFeedback() {
            QuickToolHUD.messages = []
            MicMuteSound.played = []
        }
        func press(_ service: MicMuteService, after delay: TimeInterval = 1) {
            now += delay
            service.hotkey.onPress?()
            DispatchQueue.drain()
        }
        func release(_ service: MicMuteService, after delay: TimeInterval) {
            now += delay
            service.hotkey.onRelease?()
            DispatchQueue.drain()
        }
        func isMuted(_ service: MicMuteService) -> Bool { service.isMuted && HAL.levels[microphone] == 0 }
        func isOpen(_ service: MicMuteService) -> Bool { !service.isMuted && HAL.levels[microphone] == 0.5 }
        defer {
            QuickToolHotkey.refusesRegistration = false
            HAL.reset()
            clearFeedback()
        }

        // An existing installation has no stored mode.
        var service = start(nil)
        suite.expect(isOpen(service), "the default mode leaves the microphone alone at launch")
        press(service)
        release(service, after: 1)
        suite.expect(isMuted(service) && QuickToolHUD.messages == ["muted"] && MicMuteSound.played == [.mute],
                     "toggle mutes on the press, stays muted after the release and shows its notice")
        press(service, after: 0.1)
        suite.expect(isOpen(service) && QuickToolHUD.messages == ["muted", "unmuted"]
                     && MicMuteSound.played == [.mute, .unmute], "toggle treats a quick second press as another flip")

        service = start(.pushToTalk)
        suite.expect(isMuted(service) && QuickToolHUD.messages.isEmpty && MicMuteSound.played.isEmpty,
                     "push to talk mutes at launch without a notice or a sound")
        for _ in 0..<2 {
            clearFeedback()
            press(service)
            suite.expect(isOpen(service), "holding push to talk opens the microphone at its own level")
            release(service, after: 2)
            suite.expect(isMuted(service) && QuickToolHUD.messages.isEmpty && MicMuteSound.played == [.unmute, .mute],
                         "letting go mutes again, with sounds and no notice")
        }

        // A double press, in both directions.
        clearFeedback()
        press(service)
        release(service, after: 0.1)
        press(service, after: 0.1)
        release(service, after: 0.1)
        suite.expect(isOpen(service) && QuickToolHUD.messages == ["push to mute"]
                     && MicMuteSound.played == [.unmute, .mute, .modeSwitch]
                     && UserDefaults.standard.string(forKey: DefaultsKey.micMuteHotkeyMode) == "pushToMute",
                     "a double press moves to push to mute, names it, saves it and leaves the microphone open")
        press(service)
        suite.expect(isMuted(service), "holding push to mute closes the microphone")
        release(service, after: 1)
        suite.expect(isOpen(service), "letting go of push to mute opens it")
        clearFeedback()
        NotchService.shared.showsMicrophone = true
        NotchService.shared.microphone = []
        press(service)
        release(service, after: 0.1)
        press(service, after: 0.1)
        release(service, after: 0.1)
        suite.expect(isMuted(service) && NotchService.shared.microphone == [true] && QuickToolHUD.messages.isEmpty
                     && MicMuteSound.played == [.mute, .unmute, .modeSwitch],
                     "the way back plays the same sound and uses the island when it can")

        // Presses faster than the audio queue settle on the last one.
        service = start(.pushToTalk)
        clearFeedback()
        service.hotkey.onPress?()
        now += 0.1
        service.hotkey.onRelease?()
        DispatchQueue.drain()
        suite.expect(isMuted(service) && MicMuteSound.played == [.mute],
                     "a tap that outruns the audio queue ends muted and only reports the final state")

        // A hold that cannot end with a release.
        for interrupt in ["screen lock", "shortcut recording", "teardown"] {
            service = start(.pushToTalk)
            press(service)
            suite.expect(isOpen(service) && MicMuteHoldInterruption.active != nil, "\(interrupt): the hold is watched")
            switch interrupt {
            case "screen lock": MicMuteHoldInterruption.active?.onInterrupt()
            case "shortcut recording": service.hotkey.unregister()
            default:
                service.unmuteForTeardown()
                service.suspend()
            }
            DispatchQueue.drain()
            suite.expect(interrupt == "teardown" ? isOpen(service) : isMuted(service),
                         "\(interrupt): push to talk is never left open, and uninstalling never leaves it muted")
            suite.expect(MicMuteHoldInterruption.active == nil, "\(interrupt): nothing is watched after the hold")
        }

        // Quitting. The unmute cannot wait for a queue the app will not drain.
        for (mode, held) in [(MicMuteHotkeyMode.pushToTalk, false), (.pushToTalk, true), (.pushToMute, true)] {
            service = start(mode)
            if held { press(service) }
            service.restoreBeforeTermination()
            suite.expect(isOpen(service), "\(mode.rawValue), held \(held): quitting leaves the microphone open at its own level")
            DispatchQueue.drain()
            suite.expect(isOpen(service), "\(mode.rawValue), held \(held): nothing mutes it again on the way out")
        }
        service = start(.pushToTalk)
        service.hotkey.onPress?()
        service.hotkey.onRelease?()
        service.restoreBeforeTermination()
        DispatchQueue.drain()
        suite.expect(isOpen(service), "quitting overrides a mute that is still being applied")
        let relaunched = MicMuteService(uptime: { now })
        MicMuteService.shared = relaunched
        relaunched.syncWithPreferences()
        DispatchQueue.drain()
        suite.expect(isMuted(relaunched), "push to talk mutes again at the next launch")
        service = start(.toggle)
        press(service)
        service.restoreBeforeTermination()
        DispatchQueue.drain()
        suite.expect(isMuted(service), "a mute made in toggle mode outlives a quit")

        // Settings.
        service = start(.toggle)
        UserDefaults.standard.set("pushToTalk", forKey: DefaultsKey.micMuteHotkeyMode)
        service.syncWithPreferences()
        DispatchQueue.drain()
        suite.expect(isMuted(service), "choosing push to talk mutes at once")
        service.toggle()
        DispatchQueue.drain()
        service.syncWithPreferences()
        DispatchQueue.drain()
        suite.expect(isOpen(service), "an unrelated settings change keeps a microphone the user opened by hand")
        UserDefaults.standard.set("pushToMute", forKey: DefaultsKey.micMuteHotkeyMode)
        service.syncWithPreferences()
        DispatchQueue.drain()
        suite.expect(isOpen(service), "choosing push to mute leaves the microphone open")

        service = start(.pushToTalk, enabled: false)
        suite.expect(isOpen(service), "a push mode does nothing while its shortcut is off")
        QuickToolHotkey.refusesRegistration = true
        UserDefaults.standard.set(true, forKey: DefaultsKey.micMuteShortcutEnabled)
        service.syncWithPreferences()
        DispatchQueue.drain()
        suite.expect(service.shortcutRegistrationFailed && isOpen(service),
                     "push to talk does not mute when another app owns the shortcut")

        AppFeature.micMuteAvailable = true
        service = start(.pushToTalk)
        AppFeature.micMuteAvailable = false
        service.syncWithPreferences()
        DispatchQueue.drain()
        suite.expect(isOpen(service), "turning the feature off opens a microphone push to talk had muted")

        // A call app reopening the microphone.
        let callPID: Int32 = ProcessInfo.processInfo.processIdentifier == 4242 ? 4243 : 4242
        for (mode, follows) in [(MicMuteHotkeyMode.toggle, true), (.pushToTalk, false)] {
            service = start(mode)
            UserDefaults.standard.set(true, forKey: DefaultsKey.micMuteFollowCallApps)
            service.setMuted(true)
            DispatchQueue.drain()
            HAL.processes = [(object: 100, pid: callPID, recording: true, devices: [10])]
            HAL.levels[microphone] = 0.7
            _ = HAL.notifyIfRegistered(microphone)
            DispatchQueue.drain()
            suite.expect(follows ? isOpen(service) : isMuted(service),
                         "\(mode.rawValue): a call app can only unmute the microphone in toggle mode")
        }

        // Warnings are never quiet.
        service = start(.pushToTalk)
        press(service)
        clearFeedback()
        HAL.ignoreWrites = true
        release(service, after: 1)
        suite.expect(service.hasUnconfirmedInputs && QuickToolHUD.messages == ["mute partial"]
                     && MicMuteSound.played == [.unconfirmed],
                     "a mute that cannot be confirmed after a hold warns instead of playing the mute sound")
    }
}
