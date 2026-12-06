# Internos

**Dictation that stays between us.**

Internos is a macOS menu bar utility for fully on-device voice-to-text: hold a hotkey, speak, release, and the transcription appears at your cursor in whatever app you're using. All speech processing runs on your Mac using Apple's native Speech framework. Internos makes zero network calls in the transcription path — your audio is never transmitted anywhere. Text goes straight into the focused field through the Accessibility API where the app supports it. Where it does not, Internos falls back to a brief clipboard swap, during which macOS clipboard services (Universal Clipboard, clipboard managers) can momentarily see the transcript, like any text you copy; see [PRIVACY.md](PRIVACY.md).

## Why

Tools like Wispr Flow are excellent, but they send your voice to cloud servers. Internos exists for people who want the same workflow without the hot mic phoning home: engineers under NDA, healthcare and legal folks, or anyone who reads privacy policies. The transcript of your passwords-adjacent muttering belongs to you.

## Requirements

- **macOS 27 (Golden Gate) or later**
- **Apple Silicon**
- Dictation works in every language the on-device recognizer supports; spoken commands and smart cleanup are English only

## Install

1. Download `Internos-x.y.z.dmg` from [Releases](../../releases) and open it. Drag **Internos** onto the **Applications** folder in the installer window.
2. Launch it from Applications. The setup window walks you through the three permissions it needs:
   - **Microphone** — capturing your voice while the hotkey is held
   - **Input Monitoring** — detecting the hotkey anywhere in macOS
   - **Accessibility** — inserting text at your cursor
3. Let it download the speech model (one-time; macOS stores it system-wide).
4. Hold **Right Option**, speak, release. Text appears at your cursor.

The hotkey, activation mode (push-to-talk or toggle), and microphone are configurable from the menu bar icon → Settings.

## Spoken commands

Punctuation and capitalization are automatic. On top of that, Internos recognizes explicit spoken commands after transcription (all on-device, same as everything else):

| You say | You get |
|---|---|
| "new line" | a line break |
| "new paragraph" | a blank line |
| "bullet point milk" | `• milk` (each one starts a new line) |
| "numbered item milk" | `1. milk` (numbers continue; a new paragraph resets to 1) |
| "open quote … close quote" | `“…”` |
| "open parenthesis … close parenthesis" | `(…)` |
| "hashtag yard" | `#yard` |
| "emoji thumbs up" | 👍 |
| "at sign" / "dollar sign" / "percent sign" | `@` / `$` / `%` |
| "snippet calendar link" | your saved snippet, exactly as stored |
| "literal new line" | the words `new line` (escapes exactly one command) |

Everyday words never trigger anything — "bulletproof", "newline", and "a parenthetical remark" stay plain text; commands are matched as whole spoken phrases. Emoji require the spoken word **emoji** before the name, so "she sent me a smiley face" stays literal text. Unknown names are left as spoken. The full set of supported names:

smiley face / smiley 🙂 · winking face 😉 · frowning face 🙁 · laughing face 😂 · crying face 😢 · angry face 😠 · thinking face 🤔 · heart eyes 😍 · heart ❤️ · broken heart 💔 · thumbs up 👍 · thumbs down 👎 · fire 🔥 · party popper 🎉 · rocket 🚀 · star ⭐ · check mark ✅ · cross mark ❌ · clapping hands 👏 · eyes 👀 · shrug 🤷 · skull 💀 · hundred 💯 · wave 👋 · sparkles ✨ · sunglasses 😎 · poop 💩

Matching is case-insensitive and keeps trailing punctuation ("emoji thumbs up." becomes "👍."). The table lives in `App/Sources/TranscriptCommandParser.swift` — PRs adding common names are welcome.

## Personal dictionary and snippets

Settings → Customizations holds two lists, both stored locally in `~/Library/Application Support/<bundle id>/customizations.json`:

- **Replacements** fix words the recognizer consistently gets wrong: say "cube control", get `kubectl`; say "power shell", get `PowerShell`. Matching is case-insensitive and whole-word, and the configured output is typed exactly — it's never re-interpreted as a command or another replacement.
- **Snippets** insert saved text by voice: say "snippet calendar link" and the stored content (multiline, Unicode, whatever) is inserted verbatim. The `snippet` prefix is required, so just saying the name stays ordinary text. Snippets are static text only — no variables, scripts, or lookups — and the settings window will remind you they're stored as plain text, so keep passwords out of them.

Both lists support search, enable/disable, and JSON import/export (Merge or Replace) from the same settings pane.

## Smart cleanup (optional, on-device)

Settings → Processing offers an optional cleanup pass run by a model on your Mac (nothing leaves it):

- **Off** (default) — exactly what you said, plus your commands and replacements.
- **Light** — removes "um"/"uh", accidental repetition, and false starts, and applies self-corrections ("Tuesday, actually Wednesday" → "Wednesday").
- **Polished** — Light, plus smoothing fragments into readable prose.

**Cleanup model** picks which on-device model does the work:

- **Apple Intelligence** (default) — Apple's on-device Foundation Models, the Apple Intelligence local LLM.
- **S1-mini by Superwhisper** — an open-weights text normalizer made for dictation, run on your Mac by an embedded [llama.cpp](https://github.com/ggml-org/llama.cpp). Besides filler and self-corrections it writes spoken numbers, dates, times, money, email addresses and web addresses in written form ("three fifteen p m" → "3:15pm"). Light keeps contractions, Polished writes them out. It needs a one-time 484 MB model download from Hugging Face, started from the same Settings pane and verified against a pinned SHA-256; nothing about your dictation is ever sent anywhere. It sometimes gets a number or an address wrong, so check those before sending. English only, 2,000-character cap.

Cleanup is bounded (a deadline that scales with the length of the utterance, and a length cap: 500 characters with Apple Intelligence, 2,000 with S1-mini) and always fails back to the deterministic text — a model hiccup can never eat your dictation. Longer utterances skip the model and get filler removal only. Snippet contents and replacement outputs never enter the model prompt. With Apple Intelligence as the cleanup model, Polished needs an Apple-Intelligence-eligible Mac, and Light falls back to deterministic filler removal, which runs on any supported Mac. S1-mini does not need Apple Intelligence for either level.

## Command mode

Select text anywhere, hold the **command key** on its own (default Right Command, configurable), wait for the start sound, speak an instruction — "fix the spelling", "make this friendlier", "turn this into bullet points" — and release. The selection is rewritten in place by Apple Intelligence's on-device model. Nothing leaves the Mac; the selection is read only when you hold the command key to give a command (about a fifth of a second in, once it is clear the key isn't part of an ordinary shortcut), never in the background. Any failure (no Apple Intelligence, timeout, model refusal) changes nothing — your selection stays exactly as it was. The original text is recoverable from **Copy Last Raw Dictation** after a rewrite.

## Live preview, scratch that, and languages

- **Live preview** — the floating indicator shows your words as they're recognized, while you're still speaking.
- **"Scratch that"** — say it as its own utterance to delete your previous dictation (or command-mode rewrite). One level, same app only.
- **Languages** — Settings → General → Language lists every locale the on-device recognizer supports; switching may trigger a one-time system model download. Spoken commands (new line, snippet, emoji names) remain English for now; your replacements and snippets work in any language.
- **Spelling** — Settings → General → Spelling writes English in the spelling you choose (American, British, British (Oxford), Canadian, Australian) whatever English model you dictate with, so an en_AU speaker can get American text. Off ("As recognized") by default; a fixed on-device word table, no model. Snippets, dictionary output and command-mode rewrites are never re-spelled.

## Last dictation recovery

The menu bar keeps your most recent transcript in memory (never on disk): **Copy Last Dictation**, **Paste Last Dictation** (into the app you were just using, with the same Secure-Input and focus checks as live dictation), **Copy Last Raw Dictation** (when smart cleanup changed the text), and **Clear Last Dictation**. Quitting Internos clears it — this is a recovery buffer, not a history.

## Updates

Menu bar icon → **Check for Updates…** fetches the latest release and, if you're behind, downloads and installs it in place ([Sparkle](https://sparkle-project.org), updates hosted on [GitHub releases](../../releases) and verified with an EdDSA signature plus notarization). Nothing runs without consent: Internos makes no automatic network calls until you either click the menu item or opt in to automatic checks (Sparkle's one-time prompt, or the "Check for updates automatically" toggle in Settings — roughly one request a day, silent unless an update exists). Changes per release are in [CHANGELOG.md](CHANGELOG.md).

## How it works

Three stages, all local:

1. **Capture** — `AVAudioEngine` mic tap, converted to the analyzer's native format (16 kHz mono)
2. **Transcribe** — Apple's `SpeechAnalyzer` + `SpeechTranscriber` (the same on-device engine behind system dictation, exposed as API in macOS 26)
3. **Insert** — directly into the focused text field via the Accessibility API where the app supports it (the transcript never touches the clipboard at all); otherwise a clipboard swap with a synthetic ⌘V, after which your original clipboard is restored (only if you haven't copied something new in the meantime — a fresh copy always wins)

Measured release-to-inserted-text latency: well under half a second for typical utterances.

If a password field has focus (macOS Secure Input), Internos refuses to inject anything, plays the error sound, and leaves the transcript on the clipboard so nothing is lost. The same applies if you switch apps between releasing the hotkey and the paste landing: Internos won't type into the wrong window.

## Privacy posture

- No network calls in the transcription path — verifiable with Little Snitch or any packet monitor; your audio never leaves the Mac
- No accounts, no telemetry, no transcript storage; the only things kept on disk are your settings, your dictionary and snippets, and the S1-mini model file if you download it
- Insertion prefers the Accessibility API, which bypasses the clipboard entirely. When an app doesn't support it, the fallback briefly places the transcript on the general pasteboard, where macOS services like Universal Clipboard and installed clipboard managers may observe or sync it — that's outside Internos's control. Internos marks the entry with the standard transient/concealed pasteboard types, which well-behaved clipboard managers honor (not guaranteed for all)
- The speech model is downloaded once by macOS itself (Apple's asset CDN) and shared system-wide
- The optional S1-mini cleanup model is downloaded only when you click Download in Settings, from Hugging Face, and runs in-process afterwards

Full policy: [PRIVACY.md](PRIVACY.md).

## Building from source

```sh
cd App
./scripts/make-app.sh release   # → App/build/Internos.app
```

Signs with whatever Apple Development identity is in your keychain (stable TCC grants across rebuilds).

### Releasing

```sh
cd App
./scripts/release.sh            # build → sign → notarize → staple → build DMG → notarize DMG
```

This produces both `Internos-<version>.zip` (raw app) and `Internos-<version>.dmg` (drag-to-Applications installer), each notarized and stapled.

The script also EdDSA-signs the DMG and regenerates `appcast.xml` at the repo root (the Sparkle update feed, served from the `main` branch via raw.githubusercontent.com). Publishing a release is therefore: create the GitHub release with the DMG attached, then commit and push `appcast.xml` — updaters don't see the version until the appcast lands on `main`.

One-time setup for a notarized release: `pipx install dmgbuild` (builds the styled installer window), a **Developer ID Application** certificate in the keychain, the Sparkle EdDSA key in the login keychain (`.build/artifacts/sparkle/Sparkle/bin/generate_keys`; the public key lives in `Info.plist` as `SUPublicEDKey`), and stored notary credentials:

```sh
xcrun notarytool store-credentials internos \
  --apple-id you@example.com --team-id TEAMID --password app-specific-password
```

Without a Developer ID certificate the script signs with your development identity. Without usable notary credentials it stops, because an unnotarized DMG looks like a good one until Gatekeeper refuses it on someone else's Mac; `ALLOW_UNNOTARIZED=1 ./scripts/release.sh` builds one anyway for your own Macs. Run the script with the Mac unlocked: `notarytool` cannot read its keychain profile while the screen is locked.

### The S1-mini engine

`swift build` fetches the pinned llama.cpp xcframework (`Package.swift`, by release URL and checksum); `make-app.sh` embeds its macOS slice, thinned to arm64, and re-signs it. The model file is pinned in `S1MiniModelFile` (Hugging Face repository commit and SHA-256). Two opt-in tests touch the real thing and are skipped otherwise:

```sh
cd App
INTERNOS_LIVE_S1=1 swift test --filter LiveS1MiniCleanupTests/testCleanup            # needs the model: Settings download, or INTERNOS_S1_MODEL=/path/to.gguf
INTERNOS_LIVE_S1_DOWNLOAD=1 swift test --filter LiveS1MiniCleanupTests/testDownload  # downloads 484 MB into a temp folder
```

Rerun the first after bumping the llama.cpp pin: its C API changes between releases.

## Repository layout

- `App/` — the application (SwiftPM + bundle assembly script)
- `Spike/` — the throwaway CLI that validated the pipeline first (`Spike/FINDINGS.md` has measured results)
- `Internos-PRD.md` — the product requirements document

## License

[MIT](LICENSE). Provided as-is, no warranty, no support commitment — issues and PRs are welcome but responses aren't guaranteed.

## Third-party notices

**S1-mini by Superwhisper.** The optional second cleanup model is S1-mini by Superwhisper, a derivative of Qwen3-0.6B (Copyright 2024 Alibaba Cloud), released under the Apache License 2.0 with an additional naming term. Internos does not redistribute the weights: the app downloads the unmodified `s1-mini-q4_k_m.gguf` from [superwhisper/s1-mini-GGUF](https://huggingface.co/superwhisper/s1-mini-GGUF) at a pinned revision when you ask it to. Its [LICENSE](https://huggingface.co/superwhisper/s1-mini-GGUF/blob/main/LICENSE) and NOTICE apply to that file.

**llama.cpp.** The app bundle embeds `llama.framework`, an unmodified build of [llama.cpp](https://github.com/ggml-org/llama.cpp) (release b12977), MIT License, Copyright (c) 2023-2026 The ggml authors. The full notice is in the app's About panel.

**Sparkle.** The app bundle embeds `Sparkle.framework`, an unmodified build of [Sparkle](https://sparkle-project.org) (2.10.0), which handles Check for Updates. MIT License, Copyright (c) 2006-2013 Andy Matuschak and the other holders named in its license. It includes bsdiff (Colin Percival), sais-lite (Yuta Mori), Ed25519 (Orson Peters) and SUSignatureVerifier (Mark Hamlin) under their own permissive licenses. The full text is Sparkle's [LICENSE](https://github.com/sparkle-project/Sparkle/blob/2.x/LICENSE) and is reproduced in the app's About panel.

The spelling tables (`App/Sources/SpellingTable.generated.swift`) are derived from VarCon (Variant Conversion Info), part of [SCOWL](http://wordlist.aspell.net), by Kevin Atkinson and Benjamin Titze. The source data and its README are vendored under `App/Data/varcon/`; the table is regenerated with `App/scripts/generate-spelling-table.py`. Its license, reproduced from that README as required (also shown in the app's About panel):

```
Copyright 2000-2019 by Kevin Atkinson

Permission to use, copy, modify, distribute and sell this array, the
associated software, and its documentation for any purpose is hereby
granted without fee, provided that the above copyright notice appears
in all copies and that both that copyright notice and this permission
notice appear in supporting documentation. Kevin Atkinson makes no
representations about the suitability of this array for any
purpose. It is provided "as is" without express or implied warranty.

Copyright 2016 by Benjamin Titze

Permission to use, copy, modify, distribute and sell this array, the
associated software, and its documentation for any purpose is hereby
granted without fee, provided that the above copyright notice appears
in all copies and that both that copyright notice and this permission
notice appear in supporting documentation. Benjamin Titze makes no
representations about the suitability of this array for any
purpose. It is provided "as is" without express or implied warranty.

Since the original words lists come from the Ispell distribution:

Copyright 1993, Geoff Kuenning, Granada Hills, CA
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.
3. All modifications to the source code must be clearly marked as
   such.  Binary redistributions based on modified source code
   must be clearly marked as modified versions in the documentation
   and/or other materials provided with the distribution.
(clause 4 removed with permission from Geoff Kuenning)
5. The name of Geoff Kuenning may not be used to endorse or promote
   products derived from this software without specific prior
   written permission.

THIS SOFTWARE IS PROVIDED BY GEOFF KUENNING AND CONTRIBUTORS ``AS IS'' AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL GEOFF KUENNING OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
SUCH DAMAGE.
```
