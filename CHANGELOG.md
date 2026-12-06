# Changelog

All notable changes to Internos are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed

- About panel: the license notices no longer break mid-sentence. They were stored wrapped at 75 columns and the panel wrapped them again.
- About panel: Sparkle's license notice is now included. The update framework has been embedded since 2.1.0 without one.

### Changed

- Documentation brought up to date with 2.x and 3.0: README, privacy policy, manual (which gains S1-mini troubleshooting entries), and the requirements document.

## [3.0.0] - 2026-12-05

### Added
- A second smart-cleanup model: **S1-mini by Superwhisper** (Settings →
  Processing → Cleanup model). It is a small text normalizer built for
  dictation: besides removing filler and applying self-corrections, it writes
  spoken numbers, dates, times, money, email addresses and web addresses in
  their written form ("three fifteen p m" becomes "3:15pm", "twenty three
  thousand four hundred and fifty dollars" becomes "$23,450"). It does not
  answer questions or refuse text the way a chat model can. Light keeps
  contractions; Polished writes them out. English only.
- The model runs on this Mac through an embedded copy of llama.cpp. Nothing is
  sent anywhere when you dictate. The model file is a one-time 484 MB download
  from Hugging Face that starts only when you click Download in Settings; it is
  checked against a fixed SHA-256 before it is used and can be removed from the
  same place. See PRIVACY.md.
- Dictations up to 2,000 characters, a little over two minutes of speech, are
  cleaned with S1-mini (the Apple model's limit stays 500).
- S1-mini never adds line breaks of its own: a dictation comes back with the
  breaks you asked for ("new line", "new paragraph") and no others.

### Changed
- Apple Intelligence remains the default cleanup model and smart cleanup
  remains Off by default. Nothing changes unless you pick the new model.
- The Set Cleanup Level shortcut accepts Polished without Apple Intelligence
  when S1-mini is the cleanup model.
- The app is about 14 MB larger on disk: it now carries the llama.cpp framework.

### Known limitations
- S1-mini sometimes writes a number or an address wrongly, and Internos cannot
  always tell. Seen in testing: a spoken email address written with a space
  where a dot belonged ("jane doe@example.com"). Garbled numbers that Internos
  can detect fall back to your words with filler removed. Check formatted
  numbers and addresses before sending them; Copy Last Raw Dictation always has
  what was recognized.
- When a pause makes the recognizer end a sentence early, S1-mini may attach the
  stray clause to the wrong neighbouring sentence. Identifiers spelled out
  character by character (serial numbers, checksums) can come back with hyphens
  in the wrong places.
- S1-mini applies spoken corrections, so "wait, scratch that" inside a dictation
  removes what came before it and cannot be dictated literally.
- Timing is measured on M2 and M4 Macs. On a slower Mac the longest dictations
  may wait several seconds and then fall back to filler removal.

## [2.4.1] - 2026-10-31

### Fixed
- Diagnostic log lines now go through the system's unified logging (os.Logger)
  instead of NSLog, which on macOS 27 no longer reaches `log show`. A bug
  report can again include the app's log:
  `log show --predicate 'subsystem == "net.timkennedy.internos"' --last 1h`.
  The lines carry modes, timings, character counts and error types only, never
  dictated text; see PRIVACY.md.

## [2.4.0] - 2026-10-31

### Added
- Spelling setting (Settings → General, next to Language): As recognized,
  American, British, British (Oxford), Canadian or Australian. Dictate with
  whichever English model fits your accent and have the text written in the
  spelling you want. Deterministic and on-device, built from VarCon (SCOWL).
  Off ("As recognized") by default; English recognition languages only.
  Personal-dictionary output, snippets and command-mode rewrites are never
  re-spelled; proper nouns mid-sentence are left alone. Ambiguous pairs
  (check/cheque, program/programme, tire/tyre under a British target) are left
  as recognized rather than guessed.

## [2.3.1] - 2026-10-19

### Changed
- If the clipboard held a concealed entry (a password manager's copy) before a
  clipboard-path insertion, Internos now clears the clipboard after the paste
  instead of restoring that entry. Restoring it gave the secret a new clipboard
  entry that the manager's timed clear could miss. See PRIVACY.md.
- Command mode now hands the selected text to the on-device model as marked
  data, the way smart cleanup does, so a selection that itself reads like an
  instruction is edited rather than obeyed.
- The customizations file and its folder are created owner-only from the first
  byte, instead of being created with default permissions and tightened after.

### Fixed
- "Scratch that" after an Accessibility-path insertion now checks that the
  focused field still reads as it did right after the insertion. If the caret
  moved or the text changed since (another field or document in the same app),
  nothing is deleted and the error icon shows.
- Choosing a microphone whose input node exposes no audio unit no longer
  crashes; the system default input is used instead.

## [2.3.0] - 2026-10-10

### Changed
- The command key now has to be held alone for a fifth of a second before
  command mode starts recording, so wait for the start sound before speaking
  the instruction. Ordinary shortcuts that use the same key (Right Command +
  V, Shift + Command + anything, Command-click) no longer trigger the
  "Select some text first" error or the Apple Intelligence notice, and a
  quick one no longer starts a recording. A slow one (key held longer than
  that before the second key or click) can still start one; it is cancelled
  within a tenth of a second, without an error. A key or click more than a
  second into an instruction also cancels it, with a notice saying why.
  Scrolling is not treated as a shortcut. The two notices now appear when
  the key is released rather than while it is held. Internos still
  only watches modifier keys; it learns that something else was pressed
  from a system counter, not what.

### Fixed
- Importing a customization export after renaming a snippet could leave two
  snippets with the same internal ID, which crashed Internos on that import
  and on every launch after it. IDs are now made unique on import and on
  load, so an affected file opens again without hand-editing.
- "Scratch that" deleted whole words (or to the start of the line) when the
  dictation key was already held again for the next utterance. The
  backspaces no longer pick up held modifier keys.
- "Scratch that" after a failed insertion (Secure Input, app switched) no
  longer deletes the length of an older insertion.
- Light cleanup's filler removal no longer deletes the real words "ER",
  "UH", "UM" (in capitals) or "err".
- Changing the recognition language while paused no longer un-pauses
  dictation behind a menu that still says "Resume". The change is applied on
  resume; a change made mid-dictation is applied when that dictation ends,
  and that dictation is transcribed and cleaned up as the language it was
  spoken in.
- Replacement triggers and snippet names containing punctuation now match:
  "Dr. Smith", "vs.", "e.g.", "'til", "(c)" used to save without error and
  never fire. The punctuation is part of the trigger, so "in." matches
  "in." and not the word "in" on its own. A trigger that ends in a period
  cannot be told from the same word ending a sentence ("Come in."), so it
  matches there too; the editor says so. If you have such a rule that never
  used to fire, check that you still want it. The period counts as the
  trigger's own and goes with it, except at the end of a dictation or
  before a line break, where the sentence keeps its full stop.
- A replacement whose output starts with punctuation attaches to the
  previous word (", Inc.", ".com"), as before. To keep it apart, start the
  output with a space (" .NET"); the editor now says so, and the space is
  dropped at the start of a line. Snippets are unchanged: inserted verbatim.
- A trigger containing the word "a" no longer matches the run-together
  word ("a part" matching "apart").
- Two dictations finishing back to back into an app that takes the
  clipboard path (Chromium, Electron) could paste the second transcript
  twice and lose the first. The second insertion now waits for the first
  paste to land.
- A failed save of customizations (disk error, file from a newer version)
  no longer leaves Settings showing entries that were never stored.
- "Scratch that" followed straight away by another dictation could have its
  backspaces eat into the new text; the next insertion now waits for them.
- Picking a second recognition language while the first was still being set
  up is no longer ignored, picking a working language recovers from a closed
  download window or a failed setup, and pausing during a language change
  stays paused.
- Settings shows the current cleanup level when the Shortcuts action changes
  it, instead of the level from when the window was first opened.

## [2.2.1] - 2026-09-21

### Changed
- Smart cleanup now skips the model for dictations over about 500 characters
  (was 1,000) and goes straight to filler removal. Measured on macOS 27's new
  on-device model, longer utterances waited out the full cleanup deadline of
  three to four seconds and then fell back anyway; now they insert immediately.

## [2.2.0] - 2026-09-20

### Added
- Shortcuts actions: **Toggle Dictation** (start, or stop and insert; works in
  either activation mode), **Paste Last Dictation**, and **Set Cleanup Level**.
  Find them by searching the Shortcuts action list for "Internos". None of
  them hands transcript text to Shortcuts: the last dictation stays in
  Internos's memory, as before.

### Changed
- Internos now requires macOS 27 (Golden Gate). macOS 26 users stay on 2.1.2;
  the update feed will not offer them this release.
- Sparkle updated to 2.10.0, its macOS 27 release.

## [2.1.2] - 2026-09-02

### Fixed
- Accessibility-direct insertion now verifies that the target actually
  changed. Chromium hosts the framework sniff cannot see (new Microsoft Teams
  keeps its Chromium under Contents/Helpers; Chrome and Edge installed web
  apps have no frameworks at all) report a successful insertion without
  inserting; such a write now falls back to the clipboard-swap path instead
  of losing the transcript.
- The Chromium detection result is no longer cached for the life of the app:
  a one-off failure to read an app's bundle (mid-update, unreadable volume)
  used to mark that app as safe for accessibility-direct insertion until
  Internos was restarted.
- Debug builds no longer start Sparkle at all: without a feed URL the updater
  used to show its permission prompt and raise a raw "Update Error" on a
  manual check. "Check for Updates…" is hidden when no feed is configured.
- `release.sh` now fails closed: a non-integer CFBundleVersion or an appcast
  it cannot parse aborts the build instead of silently passing the version
  gate, and the gate compares against the highest build in the appcast rather
  than the first item.
- Debug builds no longer abort if `SUFeedURL` is already absent from Info.plist.
- Only Sparkle's XPC services keep their entitlements when re-signed;
  Autoupdate no longer carries Sparkle's own application-identifier under our
  signature.
- The "Check for updates automatically" toggle now observes Sparkle's setting
  directly, so an answer to Sparkle's own permission prompt shows correctly
  even while the Settings window is already open.
- `release.sh` derives the GitHub repo from `SUFeedURL` instead of a second
  hardcoded copy, and checks for Sparkle's `generate_appcast` before building
  rather than after notarization.
- `sign-sparkle-framework.sh` fails if Autoupdate or Downloader.xpc is missing
  from the Sparkle framework, instead of silently signing a partial roster.
- The manual now describes in-place updates via "Check for Updates…" and the
  current automatic-check setting.

## [2.1.1] - 2026-09-01

### Fixed
- The 2.1.0 Electron fix now covers every Chromium-based app: CEF apps
  (Spotify, …) and Chromium browsers (Chrome, Edge, Brave, Arc, …) also
  misreport accessibility-direct insertion into web content, so all of them
  now use the proven clipboard-swap path.
- Upgrading from 2.0.x keeps an explicit "don't check for updates" choice:
  a stored opt-out now migrates to Sparkle as off instead of being discarded,
  so Sparkle's one-time permission prompt never re-asks a question you already
  answered.
- The "Check for updates automatically" toggle in Settings refreshes when the
  window is revisited, so a consent given through Sparkle's own prompt no
  longer shows as Off.

## [2.1.0] - 2026-08-31

### Fixed
- Dictating into Electron apps (Claude Desktop, Slack, VS Code, …) sometimes
  inserted nothing: the app reported a successful accessibility-direct
  insertion without actually inserting. Electron apps now always use the
  proven clipboard-swap path.

### Changed
- Updates now install in place via [Sparkle](https://sparkle-project.org):
  Check for Updates downloads, verifies (EdDSA signature + notarization), and
  relaunches — no more browser trip to GitHub. The "check at launch" setting
  became "Check for updates automatically" (about once a day); an existing
  opt-in carries over, and everything remains off until you consent.

## [2.0.1] - 2026-08-29

### Fixed
- Smart cleanup no longer inserts `<<<DICTATION` / `DICTATION>>>` around the
  text when the on-device model echoes the prompt's data markers back
  (reported on macOS 26.6.1).

## [2.0.0] - 2026-07-26

### Added
- Command mode: select text anywhere, hold the command key (default Right
  Command, configurable), speak an instruction, release — the selection is
  rewritten in place by the on-device Apple Intelligence model. The selection
  is read only at the moment of invocation; any failure leaves it untouched,
  and the original text is recoverable via Copy Last Raw Dictation.
- Live transcript preview: the floating indicator shows your words as they're
  recognized, while you're still speaking.
- "Scratch that": say it as its own utterance to delete the previous dictation
  or command-mode rewrite (one level, same app only).
- Recognition languages: Settings → Language lists every locale the on-device
  recognizer supports; switching may trigger a one-time system model download.
  Spoken commands remain English for now.

### Fixed
- Smart cleanup could return a reply to a long dictation instead of the
  dictation itself. The text is now passed to the model as labelled data rather
  than as the prompt, and an output that dropped half the speaker's words is
  rejected the way invented links and prose refusals already were.
- Smart cleanup no longer discards the faithful revision of a long utterance
  while accepting a short drifted one: the time limit scales with the length of
  the dictation, and the input cap was lowered to a length the model can
  actually finish inside it. Longer utterances take the deterministic path.
- Cleanup results are reproducible for the same words: the model now samples
  greedily instead of randomly.
- Filler removal now catches held hesitations ("ummm", "uhh", "hmmm"), not just
  their short spellings.
- A dictated question with no question mark — the recognizer often omits it —
  could come back answered instead of tidied. Question shape is now judged by
  the opening word, not the punctuation.
- Command-mode rewrites are reproducible for the same selection and instruction.

### Changed
- Light cleanup no longer requires Apple Intelligence. Without the model it is
  deterministic filler removal, which any supported Mac can run; only Polished
  needs an eligible Mac. Previously an ineligible Mac had the whole feature
  forced to Off, so "um" and "uh" removal was unreachable there.
- Settings explains that dictation containing a spoken command or snippet gets
  filler removal only, so it stops reading as inconsistent behavior.
- Insertion now prefers the Accessibility API, placing text directly into the
  focused field. On that path the transcript never touches the clipboard; the
  clipboard swap remains only as a fallback for apps without Accessibility
  text support.

## [1.2.0] - 2026-07-14

### Added
- Personal dictionary: configurable spoken-phrase replacements ("cube control" →
  `kubectl`), matched whole-word and case-insensitively, output typed exactly as
  configured. Managed in Settings → Customizations with search, enable/disable,
  and JSON import/export (Merge or Replace).
- Voice-triggered snippets: "snippet <name>" inserts saved text verbatim
  (multiline and Unicode safe, 16 KB limit, static text only).
- Structured voice commands: "new line", "new paragraph", "bullet point",
  "numbered item" (with automatic numbering and paragraph resets), "open/close
  quote", "open/close parenthesis", and a "literal" escape that keeps the next
  command as plain words.
- Optional on-device smart cleanup (Settings → Processing; off by default):
  Light removes filler, repetitions, false starts, and applies self-corrections;
  Polished also smooths fragments into prose. Runs entirely on-device via Apple
  Intelligence (Foundation Models), bounded by a two-second deadline and output
  validation, and always falls back to the deterministic transcript. Requires an
  Apple-Intelligence-eligible Mac.
- Last-dictation recovery in the menu bar: Copy, Paste (into the app you were
  just using, with the usual Secure Input and focus checks), Copy Raw (when
  cleanup changed the text), and Clear. Held in memory only; quitting clears it.
- Settings window rebuilt as a resizable General / Processing / Customizations
  layout, including a spoken-command reference.

## [1.1.0] - 2026-07-14

### Fixed
- Back-to-back dictations now always insert in recording order, even when a later
  utterance finishes transcribing first, and an earlier utterance's completion can
  no longer flicker the menu-bar icon, hide the indicator, or play sounds over a
  newer recording.
- Clipboard restoration no longer overwrites content you copied right after
  dictating: the original clipboard is put back only if the pasteboard still holds
  the injected transcript.
- The transcript is pasted only into the app that was frontmost when you released
  the hotkey. If you switch apps during finalization (or that app quits), Internos
  refuses to paste, keeps the transcript on the clipboard, and shows the error state.
- Pause now cancels all in-flight work: nothing is inserted after you pause, and a
  transcription finishing while paused can no longer flip the icon back to idle. A
  transcript that had already completed is preserved on the clipboard, not injected.
- Releasing the dictation key while its left-side twin is held down (e.g. Right
  Option released while Left Option is held) now correctly stops recording, and a
  briefly disabled event tap can no longer leave a recording stuck on.
- Setup failures (model install, event tap) now stay visible as a persistent error
  instead of quietly reverting to the idle icon after a few seconds.
- The setup window no longer reports the speech model as installed until macOS
  actually reports it installed, shows download errors in the window itself, and
  ignores repeated Download clicks while an attempt is running.
- A failed model download no longer leaves its progress timer running forever.
- A synthetic paste that can't be constructed is now reported as an error (with the
  transcript preserved on the clipboard) instead of being silently reported as
  success.

### Changed
- The injected transcript is now tagged with the standard transient/concealed
  pasteboard marker types so well-behaved clipboard managers skip it.
- README and privacy policy now describe the clipboard-swap insertion accurately:
  the transcript briefly passes through the general pasteboard, where Universal
  Clipboard or clipboard managers may observe it. Claims about Internos's own
  network behavior are unchanged (still zero calls in the dictation path).

## [1.0.8] - 2026-07-07

### Fixed
- Requesting Input Monitoring during onboarding now reliably registers Internos
  in the System Settings pane (previously the app could be impossible to grant:
  the request API alone sometimes created no entry to toggle).

### Changed
- Menu bar icon now uses the app's waveform-and-mic glyph when idle (and a
  slashed waveform when paused) instead of a generic microphone, so the menu
  bar presence is recognizably Internos. Recording, transcribing, and error
  states keep their existing symbols.

## [1.0.7] - 2026-07-07

### Added
- "About Internos" menu item showing the standard About panel (version, build,
  copyright).

## [1.0.6] - 2026-07-07

First open-source release: the repository is now public under the MIT
license, with a [privacy policy](PRIVACY.md) and a full correctness and
security review behind it.

### Added
- "Check for Updates…" menu item. Queries the GitHub latest-release API on
  demand and offers the release page when a newer version exists. User-initiated
  only — Internos still makes zero automatic network calls.
- Optional "Check for updates at launch" setting (default off). When enabled,
  one request to GitHub at startup, silent unless an update is available.

### Fixed
- Rapidly starting a new dictation while the previous one was still finalizing
  no longer leaves the menu bar icon reading idle and the voice-print indicator
  hidden during the new recording.
- Two dictations within 300 ms no longer overwrite the clipboard contents saved
  from before the first one.
- If the clipboard was empty before dictating, it is now cleared again after
  insertion instead of keeping the transcript.
- Failed microphone starts no longer leak the audio tap; a data race between
  the audio thread and stop() was removed.
- Update check hardening: version comparison is component-wise, and only
  https release URLs are ever opened.

## [1.0.5] - 2026-07-07

### Added
- Spoken hashtags: "hashtag yard" is inserted as `#yard`.
- Spoken emoji with an explicit prefix: "emoji thumbs up" is inserted as 👍.
  The `emoji` keyword is required so literal speech ("she sent me a smiley
  face") is never converted. ~28 common names supported.
- Explicit spoken symbols: "at sign" → `@`, "dollar sign" → `$`,
  "percent sign" → `%`.
- Test target (`swift test`) covering the substitution rules.

## [1.0.4] - 2026-07-02

### Added
- Drag-to-Applications DMG installer, notarized and stapled.

### Fixed
- Debug builds now use a distinct bundle ID (`net.timkennedy.internos.debug`)
  so development copies never steal TCC permission grants from an installed
  release copy.

## [1.0.3] - 2026-07-02

### Added
- First notarized, distributable build (Developer ID signed, stapled).

## [1.0.2] - 2026-07-02

### Changed
- Recording indicator upgraded to a live voice-print visualization.

### Fixed
- Transcript content is no longer written to the unified log (lengths only).

## [1.0.1] - 2026-07-02

### Fixed
- Microphone access broken under the hardened runtime.

## [1.0.0] - 2026-07-02

Initial release.

### Added
- Hold-to-dictate (push-to-talk) and toggle activation modes with a
  configurable global hotkey (default: Right Option).
- Fully on-device transcription via Apple's `SpeechAnalyzer`/`SpeechTranscriber`
  (macOS 26+, Apple Silicon, en-US).
- Text insertion at the cursor via clipboard swap with clipboard restore.
- Secure Input detection: refuses to inject into password fields and preserves
  the transcript on the clipboard instead.
- Menu bar shell, settings (hotkey, activation mode, microphone, sounds),
  permission onboarding, and speech model download UI.

[Unreleased]: https://github.com/tksunw/InterNos/compare/v3.0.0...HEAD
[3.0.0]: https://github.com/tksunw/InterNos/compare/v2.4.1...v3.0.0
[2.4.1]: https://github.com/tksunw/InterNos/compare/v2.4.0...v2.4.1
[2.4.0]: https://github.com/tksunw/InterNos/compare/v2.3.1...v2.4.0
[2.3.1]: https://github.com/tksunw/InterNos/compare/v2.3.0...v2.3.1
[2.3.0]: https://github.com/tksunw/InterNos/compare/v2.2.1...v2.3.0
[2.2.1]: https://github.com/tksunw/InterNos/compare/v2.2.0...v2.2.1
[2.2.0]: https://github.com/tksunw/InterNos/compare/v2.1.2...v2.2.0
[2.1.2]: https://github.com/tksunw/InterNos/compare/v2.1.1...v2.1.2
[2.1.1]: https://github.com/tksunw/InterNos/compare/v2.1.0...v2.1.1
[2.1.0]: https://github.com/tksunw/InterNos/compare/v2.0.1...v2.1.0
[2.0.1]: https://github.com/tksunw/InterNos/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/tksunw/InterNos/compare/v1.2.0...v2.0.0
[1.2.0]: https://github.com/tksunw/InterNos/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/tksunw/InterNos/compare/v1.0.8...v1.1.0
[1.0.8]: https://github.com/tksunw/InterNos/compare/v1.0.7...v1.0.8
[1.0.7]: https://github.com/tksunw/InterNos/compare/v1.0.6...v1.0.7
[1.0.6]: https://github.com/tksunw/InterNos/compare/v1.0.5...v1.0.6
[1.0.5]: https://github.com/tksunw/InterNos/compare/v1.0.4...v1.0.5
[1.0.4]: https://github.com/tksunw/InterNos/compare/v1.0.3...v1.0.4
[1.0.3]: https://github.com/tksunw/InterNos/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/tksunw/InterNos/compare/v1.0.1...v1.0.2
[1.0.1]: https://github.com/tksunw/InterNos/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/tksunw/InterNos/releases/tag/v1.0.0
