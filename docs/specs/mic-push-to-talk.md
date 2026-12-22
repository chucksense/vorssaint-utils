# Mic Mute: push to talk, push to mute, and sound feedback

Status: built, waiting for hardware testing. Upstream PR later; leave this file out of it.

Goal: add push to talk and push to mute to Vorssaint's Mic Mute. Hold the shortcut to talk (or to mute), double-tap it to swap between the two, and hear a sound when the microphone opens or closes.

## Behavior

### Hotkey modes

Setting: **Shortcut behavior** (`micMuteHotkeyMode`), shown only while the Mic Mute shortcut is on.

| Mode | At rest | While the shortcut is held | Double-tap |
| --- | --- | --- | --- |
| Toggle (default) | unchanged | each press flips mute, as today | none (two presses = two flips) |
| Push to talk | muted | unmuted | switch to Push to mute |
| Push to mute | unmuted | muted | switch to Push to talk |

- Toggle stays the default so existing users see no change.
- Entering a push mode (from Settings or by double-tap) applies that mode's rest state at once. At launch with the shortcut on and a push mode selected, the rest state is applied; Push to talk therefore mutes on launch.
- The mode persists across relaunches.
- Launch and Settings changes are silent: no HUD and no sound, except warnings.
- If the shortcut cannot be registered (another app owns it), the service behaves as Toggle. Push to talk must not mute a microphone that no key can reopen.
- Leaving a push mode for Toggle, or turning the shortcut off, keeps the current mute state. The buttons still work.
- Quitting in either push mode unmutes the microphone before the app exits, since no key could reopen it afterwards. Quitting mid-call therefore leaves the user live. A mute made in Toggle still outlives a quit. A crash or force quit cannot run this, so the microphone stays muted until the next launch.

### Double-tap

A double-tap is: press 1 held no longer than **tap max** (250 ms), and press 2 arriving within **double-tap window** (350 ms) of press 1's key-down. Both constants are tunable; settle them by feel on hardware.

- Press 1 acts normally (Push to talk opens the mic briefly). Detection never delays a press, so a single press is never slowed down. The brief open on press 1 is accepted.
- Press 2, when it qualifies, switches mode and applies the new rest state. Its release is ignored.
- A long hold followed by a quick re-press is not a double-tap (press 1 exceeded tap max).
- Press 3 after a double-tap starts a fresh sequence; triple-tap does not switch twice.

### Holding

- Key auto-repeat while held is ignored: only the first key-down of a hold counts.
- A release with no matching press is ignored.
- If the hold cannot finish normally, the mic returns to the mode's rest state: shortcut unregistered while held (shortcut recording, disabling the shortcut, changing modes, feature turned off), screen lock, sleep. No stuck-open mic in Push to talk.
- A release reported after the modifiers lift first must still end the hold. Verify on hardware with the remapped single key and with the bare chord; if macOS drops the release in some order, end the hold on the next modifier change via the same rest-state fallback.

### Visual feedback

- Hold transitions in push modes are quiet: no HUD, no island notice, no mascot reaction.
- A mode switch shows the HUD (or island) with "Push to talk" / "Push to mute" on the second press, without waiting for the audio controls. A failure replaces it with the warning.
- Warnings are never quiet: a mute or restore that cannot be confirmed shows its existing warning HUD in every mode.
- Toggle mode keeps today's HUD and island behavior.

### Sound feedback

Setting: **Play a sound when the microphone turns on or off** (`micMuteSoundFeedback`), default off.

- Three bundled sounds in `Resources/Sounds`, approved by ear on 2026-12-22:
  - `mic-mute.wav`: the microphone closed.
  - `mic-unmute.wav`: the microphone opened.
  - `mic-mode-switch.wav`: switched between Push to talk and Push to mute, in either direction.
- `Tools/make-mic-sounds.py` generates all three from oscillators, noise and filters. No recordings are used. Rerunning the script reproduces the files byte for byte; change a sound by editing the script, not the WAV.
- No sound picker: the bundled sounds are the only choice.
- If the first sound is clipped on Bluetooth output, play a moment of silence first to wake the output.
- Plays when a change is confirmed (the publication point in `MicMuteService` that today drives the HUD), not on key-down, so the sound never claims a state the controls did not reach.
- A superseded sweep publishes nothing and plays nothing; the sound always matches the final state.
- An unconfirmed mute plays the system warning sound alongside the existing warning HUD.
- Applies in all three modes, including quiet hold transitions.
- A mode switch plays only `mic-mode-switch.wav`, in either direction, once the new rest state is confirmed. It replaces the mute or unmute sound for that change, and plays even if the mic was already in that state. The HUD names the new mode.
- Plays on the default output device.

### Interactions

- **Let call apps unmute the microphone**: ignored while a push mode is active, since a call app's unmute would break the rest state. The stored setting is kept and applies again in Toggle mode.
- **Buttons outside the hotkey** (menu panel, notch, command bar, Settings): keep toggling the current state. The next hotkey press resumes mode behavior.
- **Menu bar indicator**: unchanged; shows muted whenever the mic is muted, including Push to talk at rest.

## Implementation

1. **`QuickToolHotkey`**: register for `kEventHotKeyReleased` as well as `kEventHotKeyPressed` in the shared handler; add `onRelease`. Instances without `onRelease` keep claiming their own release events so nothing leaks to other handlers. Pattern: `WindowLayoutService.ensureHotKeyEventHandler`.
2. **Gesture state machine** (`MicMuteHotkeyGesture`, pure, in `MicMuteSupport.swift`): input = press/release/cancel with a timestamp and current mode; output = `setMuted(Bool, quiet:)`, `switchMode(to:)`, or nothing. Clock injected. Holds the tap and double-tap constants.
3. **`MicMuteService`**:
   - Route `hotkey.onPress`/`onRelease` through the gesture; cancel on `suspend()`, `syncWithPreferences()` re-registration, screen lock and sleep.
   - Add a `quiet` path to `apply` so hold transitions skip HUD, island and mascot but keep warnings.
   - Apply the mode's rest state in `syncWithPreferences()` when a push mode is active.
   - Skip call-app following while a push mode is active.
   - Play feedback sounds at the publication point next to the HUD.
4. **Defaults**: `micMuteHotkeyMode` (string: `toggle` / `pushToTalk` / `pushToMute`), `micMuteSoundFeedback` (bool).
5. **Settings** (`QuickToolsSettings` Mic Mute section): mode picker plus caption under the shortcut row; sound toggle. Add both to `SettingsDirectory` search. `build.sh` copies `Resources/Sounds` into the app bundle, as it does `Resources/Gifs`.
6. **Strings**: new `Localization` fields (mode label, three mode names, mode caption, sound toggle and caption, two mode-switch HUD messages) in all 18 languages: 16 files plus English and Portuguese in `Localization.swift`. The HUD reuses the mode names.
7. **README**: user-facing lines, in the repo's existing voice. Leave `CHANGELOG.md` to the maintainer; describe the user-visible effect in the pull request.

## Verification

Build and test on the Apple Silicon MacBook Pro (M4 Max). This Linux workstation cannot compile the app.

- `./build.sh --test-suite=<new gesture suite>`: tap, hold, auto-repeat, double-tap in each push mode, long hold then quick re-press, triple-tap, orphan release, cancel while held.
- `./build.sh --test` for affected suites, app build, `--selftest`.
- Manual on hardware, with the remapped single key and the bare Ctrl-Opt-Shift-M chord:
  - Push to talk: hold to talk in a call app; confirm the far end hears speech only while held and the first syllable is not clipped.
  - Double-tap swaps modes; HUD names the new mode; rest state is right.
  - Sounds play on confirmed changes and match the final state under fast tapping.
  - Release modifiers before M: mic returns to rest.
  - Open shortcut recording while holding: mic returns to rest.
  - Relaunch in Push to talk: mic is muted.
  - Toggle mode behaves exactly as before.

Already checked on Linux: the production service, compiled against stand-in audio headers, passes the `mic-shortcut` suite and the existing input-volume suite. Not compiled there: `QuickToolHotkey`, `MicMuteFeedback`, `NotchService`, the Settings page and `build.sh`.

## Open questions

- A device whose mute can never be confirmed (some virtual inputs) shows the warning after every hold in Push to talk. See whether that happens on real hardware before changing it.

- The two timing constants: settle by feel.
- Unmute latency on hardware: measure; if the first syllable clips, investigate the first unmute write before anything else.
