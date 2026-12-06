# Privacy Policy

Internos is built on one premise: your voice is processed entirely on your Mac, and Internos never transmits your words anywhere.

## The short version

- All speech processing happens on-device, using Apple's Speech framework.
- Audio is never recorded to disk, transmitted, or retained. It exists only in memory during an utterance.
- Transcripts are never stored, logged, or transmitted by Internos. The app's diagnostic log (the macOS unified log, readable with `log show`) records events, timings, character counts and error types only, never dictated, selected or clipboard text. To insert text, the transcript briefly passes through the macOS general pasteboard (see "The clipboard" below), which other clipboard-aware software on your system can observe.
- There is no telemetry, no analytics, no crash reporting, no accounts, and no data collection of any kind.
- Internos makes zero network calls in the dictation path. You can verify this with Little Snitch or any packet monitor.

## What Internos stores

Configuration, and one optional model file:

- Settings (hotkey choice, activation mode, microphone selection, smart-cleanup mode, toggles) in the standard macOS preferences store (`UserDefaults`).
- Your personal dictionary and snippets in a local JSON file, `~/Library/Application Support/<bundle id>/customizations.json`, readable only by your user account. It contains what you typed into Settings — never transcripts, never audio, never model output. Export happens only when you choose Export and pick a location; nothing is placed in iCloud automatically.
- The S1-mini model file, only if you download it (see "The only network activity" below), in `~/Library/Application Support/<bundle id>/Models/`. It is the published model, the same file for everyone, and holds nothing of yours.

Nothing else is persisted. In particular, the "last dictation" the menu offers to copy or paste again lives in process memory only: it is never written to disk or logs, and quitting Internos erases it.

## Smart cleanup (Apple Intelligence)

The optional smart-cleanup feature (off by default) uses Apple's Foundation Models framework — the on-device Apple Intelligence language model. When enabled, your transcribed text is processed by that model **on this Mac**: no network request, no cloud model, no fallback service, and Internos never logs the text sent to or returned from it. Snippet contents and personal-dictionary outputs are excluded from what the model sees. Internos does not read surrounding text, selected text, window titles, or clipboard contents to give the model context. Turning the feature off (or lacking an Apple-Intelligence-eligible Mac) changes nothing about dictation itself.

## Smart cleanup (S1-mini by Superwhisper)

Since 3.0 you can choose a different model for smart cleanup: S1-mini by Superwhisper, an open-weights text normalizer. It is off unless you select it in Settings → Processing, and it is held to the same rules as the Apple model: your transcribed text is processed **on this Mac**, inside the Internos process, by an embedded copy of the open-source [llama.cpp](https://github.com/ggml-org/llama.cpp) library. There is no server, no local network socket, no cloud model and no fallback service, and Internos never logs the text sent to or returned from the model (the library's own logging is switched off). Snippet contents and personal-dictionary outputs are excluded from what the model sees, and no surrounding text, selection, window title or clipboard content is given to it. Superwhisper is not involved in running the model and receives nothing.

If you select S1-mini but have not downloaded it, or remove it, dictation is not sent to the Apple model instead: cleanup falls back to removing filler words only.

The model file itself has to be downloaded once; see "The only network activity" below.

## Insertion and the clipboard

Internos inserts text directly into the focused field through the macOS Accessibility API whenever the target app supports it. On that path the transcript **never touches the clipboard** — nothing for Universal Clipboard or clipboard managers to see.

When an app doesn't support direct insertion, Internos falls back to a clipboard swap: it briefly places the transcript on the general pasteboard, pastes it, and restores your previous clipboard contents about a third of a second later (unless you copied something new in that window — a newer copy is never overwritten). While the transcript is on the pasteboard, it is visible to anything on your system that watches the clipboard: macOS features like Universal Clipboard may sync it to your other devices, and installed clipboard managers may record it. That is how the macOS pasteboard works and is outside Internos's control. Internos tags the entry with the standard `org.nspasteboard` transient and concealed marker types, which ask clipboard tools to skip or conceal it; well-behaved managers honor these markers, but they are a convention, not a guarantee.

If what was on your clipboard before dictation was itself a concealed entry (the way password managers mark a copied password), Internos does not put it back after the paste; it clears the clipboard instead. Writing it back would hand the secret a fresh clipboard entry that the password manager's own timed clear may no longer recognise as its own.

If a password field has focus (macOS Secure Input), Internos refuses to paste and instead leaves the transcript on the clipboard so it isn't lost. The same recovery applies when insertion is blocked for other reasons (for example, you switched apps before the paste landed, or Accessibility permission was revoked).

## Command mode and selected text

Command mode rewrites text you have selected, using the same on-device Apple Intelligence model as smart cleanup. Internos reads your selected text **only when you hold the command key to give a command** — an explicit, deliberate invocation — and sends it, with your spoken instruction, to the on-device model. It is never read in the background, never used as ambient context for dictation, never logged, and never transmitted. If the rewrite fails for any reason, your selection is left untouched.

## The only network activity

Three cases, none in the dictation path, none carrying any of your data (smart cleanup, replacements, snippets, and commands all run locally and add no network activity):

1. **Speech model download.** On first run, macOS itself downloads Apple's on-device speech model from Apple's servers. This is a system asset, shared across apps, fetched by macOS — not by Internos.
2. **Update check.** If you click "Check for Updates…" (or opt in to automatic checks — Sparkle's one-time prompt or the off-by-default "Check for updates automatically" setting), Internos fetches the update feed and, when you accept an update, the installer from GitHub over HTTPS. The requests contain no personal data, no identifiers, and nothing about your usage. Updates are handled by the open-source [Sparkle](https://sparkle-project.org) framework with its analytics-free defaults: no system-profile reporting, nothing sent beyond the fetch itself. With automatic checks off and the menu item unclicked, Internos makes no update requests.
3. **S1-mini model download.** Only if you click **Download** next to the S1-mini model in Settings → Processing. Internos then makes one HTTPS request for the model file (484 MB) to Hugging Face, `huggingface.co`, which redirects to its download servers. The request names a fixed file at a fixed revision and carries no personal data, no identifiers, no cookies, and nothing about your usage; like any download, it shows the server your IP address. The file is checked against a SHA-256 built into the app before it is used, and one that does not match is deleted. It is stored in `~/Library/Application Support/<bundle id>/Models/` and deleted when you click **Remove**. Nothing is ever uploaded, and the model is not updated or re-fetched in the background.

If you never click Check for Updates, never turn on automatic checks and never click Download, Internos itself makes no network requests at all.

## Permissions

Internos asks for three macOS permissions, used solely for the functions named: Microphone (capturing your voice while dictating), Input Monitoring (detecting the hotkey), and Accessibility (inserting text at your cursor). None of these are used for anything else.

The three actions Internos offers to the Shortcuts app (Toggle Dictation, Paste Last Dictation, Set Cleanup Level) do what their menu and hotkey equivalents do, and nothing more: none of them returns dictated text to Shortcuts or to any other app. Anything that can run your shortcuts can start a dictation or paste the last one; both are as visible and audible as doing it by hand.

The hotkey watch sees modifier keys only. To tell a command-key hold from an ordinary shortcut such as ⌘C, Internos also reads macOS's running count of key presses, mouse clicks and mouse drags. The count says that something was pressed, never which key or where; it is compared and discarded, not stored or logged.

## Changes

If any of the above ever changes, this document changes with it, in the same commit. The source is public; the policy is verifiable against the code at any time.
