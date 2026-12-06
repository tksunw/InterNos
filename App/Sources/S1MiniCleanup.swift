// Optional second cleanup engine: S1-mini by Superwhisper, a 0.6B text
// normalizer fine-tuned from Qwen3-0.6B, run in-process by the embedded
// llama.cpp framework. No server, no socket, no network in the dictation path:
// the only network use is the one-time model download the user starts in
// Settings (S1MiniModelStore).
//
// Same contract as the Apple engine (SmartCleaning): only ordinary text
// segments arrive, every failure is a soft nil, and nothing here logs content.
//
// The model is not a chat model. It was trained on one exact input shape, and
// anything else produces blank or garbled output:
//   - the system prompt below, word for word
//   - a control line, a newline, then the transcript
//   - Qwen3's chat template with an EMPTY think block opening the answer
//   - greedy decoding
// Source: the model card at huggingface.co/superwhisper/s1-mini (commit 88f6b15).

import Foundation
import llama
import os

/// Which model runs smart cleanup. A setting (AppSettings, the Settings picker)
/// and a pipeline input (ProcessingSettings).
enum CleanupEngine: String, CaseIterable, Identifiable, Sendable {
    case apple
    case s1mini
    var id: String { rawValue }
    var label: String {
        switch self {
        case .apple: "Apple Intelligence"
        // The license requires this exact name and capitalization wherever the
        // model is used ("S1-mini" by "Superwhisper").
        case .s1mini: "S1-mini by Superwhisper"
        }
    }
}

/// Shown in the About panel with the other third-party notices. The S1-mini
/// paragraph is the model's NOTICE file; its license requires the name wherever
/// the model is used. llama.cpp's MIT license requires its notice with the binary.
enum S1MiniNotices {
    /// One paragraph is one line, like `SpellingNormalizer.varconNotice`: the
    /// About panel wraps it to its own width.
    static let text = """
    S1-mini by Superwhisper (optional cleanup model, downloaded separately)
    Copyright 2026 Superwhisper

    This work is a derivative of Qwen3-0.6B, Copyright 2024 Alibaba Cloud, \
    licensed under the Apache License, Version 2.0, with the additional term \
    that the model is identified by its original name, "S1-mini" by \
    "Superwhisper". License: https://huggingface.co/superwhisper/s1-mini-GGUF

    llama.cpp (embedded as llama.framework)

    MIT License

    Copyright (c) 2023-2026 The ggml authors

    Permission is hereby granted, free of charge, to any person obtaining a copy \
    of this software and associated documentation files (the "Software"), to deal \
    in the Software without restriction, including without limitation the rights \
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell \
    copies of the Software, and to permit persons to whom the Software is \
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all \
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR \
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, \
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE \
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER \
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, \
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE \
    SOFTWARE.
    """
}

enum S1MiniPrompt {
    static let system = "You are a text normalizer for speech-to-text transcripts. "
        + "The input begins with a control line specifying the styling, structure, "
        + "and context settings; clean the transcript to match those settings and "
        + "output only the cleaned text."

    /// The cleanup level picks the register, the only axis Internos exposes.
    /// Light is `semi-formal` (standard written English, contractions kept);
    /// Polished is `formal` (contractions expanded). The two casual registers
    /// lowercase sentence starts, which no Internos level asks for.
    static func styling(for mode: CleanupMode) -> String? {
        switch mode {
        case .off: nil
        case .light: "semi-formal"
        case .polished: "formal"
        }
    }

    /// `prose` and `general` are fixed: `lists` emits Markdown bullets and `email`
    /// invents a greeting/sign-off layout, and Internos inserts into arbitrary apps.
    static func controlLine(styling: String) -> String {
        "[Styling: \(styling)] [Structure: prose] [Context: general]"
    }

    /// Everything before the transcript. Tokenized with special tokens parsed.
    static func head(styling: String) -> String {
        "<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n\(controlLine(styling: styling))\n"
    }

    /// Everything after the transcript: end of the user turn, then the assistant
    /// turn opened with the empty think block the model was trained on.
    static let tail = "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
}

/// The pinned model file. Pinned by repository commit and SHA-256 because the
/// Hugging Face repository carries no release tags (checked 2026-12-04); the
/// commit keeps the URL immutable and the hash is what the installer verifies.
enum S1MiniModelFile {
    static let fileName = "s1-mini-q4_k_m.gguf"
    static let commit = "34add00a48a2e5d24e5a4ee5405a99620a3a240c"
    static let downloadURL = URL(
        string: "https://huggingface.co/superwhisper/s1-mini-GGUF/resolve/\(commit)/\(fileName)")!
    static let sha256 = "3b41ebe2502cbd03e811d5d16b022f5ab551eda58d62597d152f89535003c634"
    static let byteCount: Int64 = 484_219_808

    /// `~/Library/Application Support/<bundle id>/Models/`, beside customizations.json,
    /// so a debug build keeps its own copy.
    static func directory() -> URL {
        CustomizationStore.defaultFileURL().deletingLastPathComponent()
            .appendingPathComponent("Models", isDirectory: true)
    }

    static func defaultURL() -> URL { directory().appendingPathComponent(fileName) }

    /// The installed file, or nil. The size check is the cheap guard against a
    /// truncated file; the SHA-256 was verified when the file was installed.
    static func installedURL(at url: URL = defaultURL()) -> URL? {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        return size == byteCount ? url : nil
    }
}

/// Owns the loaded model. Every llama call runs on one serial queue: the
/// library's context is not thread-safe, and generation blocks for hundreds of
/// milliseconds, which must not sit on a Swift concurrency thread.
final class S1MiniRuntime: @unchecked Sendable {
    static let shared = S1MiniRuntime()

    /// Prompt plus answer for a 2,000-character dictation is about 1,400 tokens
    /// of ordinary prose (a denser text that does not fit is skipped, see `run`);
    /// the model's own 40,960 default costs 4.6 GB of KV cache (measured
    /// 2026-12-04), this costs about 570 MB resident in total.
    static let contextTokens: Int32 = 2048

    /// ponytail: how long the model stays loaded with no dictation. It holds
    /// ~570 MB; a reload is 0.6 s with the file in the page cache (M4,
    /// 2026-12-04) and overlaps the next recording through `prewarm`. Shorter
    /// frees memory sooner at the price of more first-utterance reloads.
    static let idleUnloadDelay: TimeInterval = 15 * 60

    private let queue = DispatchQueue(label: "net.timkennedy.internos.s1mini", qos: .userInitiated)

    // Queue-confined state.
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    private var batch: OpaquePointer?
    private var loadedPath: String?
    private var idleUnload: DispatchWorkItem?

    private static let backend: Void = {
        // llama.cpp logs to stderr by default. Silence it entirely: nothing from
        // the model layer belongs in the app's output, and it keeps the
        // never-log-content rule independent of what the library chooses to print.
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()

    private static let exitHook: Void = {
        atexit { S1MiniRuntime.shared.shutdown() }
    }()

    /// Loads the model ahead of the first cleanup, so the load overlaps the
    /// recording instead of the deadline. Safe to call repeatedly.
    func prewarm(modelURL: URL) {
        queue.async { [self] in
            _ = ensureLoaded(path: modelURL.path)
            scheduleIdleUnload()
        }
    }

    func unload() {
        queue.async { [self] in free() }
    }

    /// Frees the model and waits for it. Runs at process exit (see `ensureLoaded`).
    func shutdown() {
        queue.sync { free() }
    }

    /// One cleanup. nil on any failure: model missing or unloadable, prompt too
    /// long for the context, a decode error, a truncated answer, cancellation.
    func generate(styling: String, transcript: String, modelURL: URL) async -> String? {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    let result = run(
                        styling: styling, transcript: transcript, path: modelURL.path,
                        isCancelled: { cancelled.withLock { $0 } })
                    scheduleIdleUnload()
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    // MARK: - queue-confined

    private func scheduleIdleUnload() {
        idleUnload?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.model != nil else { return }
            self.free()
            Log.info("S1-mini unloaded after idle")
        }
        idleUnload = work
        queue.asyncAfter(deadline: .now() + Self.idleUnloadDelay, execute: work)
    }

    private func free() {
        if let batch { llama_batch_ext_free(batch) }
        if let sampler { llama_sampler_free(sampler) }
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        batch = nil
        sampler = nil
        context = nil
        model = nil
        loadedPath = nil
    }

    private func ensureLoaded(path: String) -> Bool {
        if model != nil, loadedPath == path { return true }
        free()
        _ = Self.backend
        let start = ContinuousClock.now

        guard let model = llama_model_load_from_file(path, llama_model_default_params()) else {
            Log.error("S1-mini model failed to load")
            return false
        }
        var contextParams = llama_context_default_params()
        contextParams.n_ctx = UInt32(Self.contextTokens)
        contextParams.n_batch = UInt32(Self.contextTokens)
        guard let context = llama_init_from_model(model, contextParams) else {
            llama_model_free(model)
            Log.error("S1-mini context failed to initialize")
            return false
        }
        // Greedy: normalization is a deterministic edit, and the file's own
        // sampling metadata (temp 0.6, inherited from Qwen3) is wrong for it.
        guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
            llama_free(context)
            llama_model_free(model)
            return false
        }
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        guard let batch = llama_batch_ext_init(context) else {
            llama_sampler_free(sampler)
            llama_free(context)
            llama_model_free(model)
            return false
        }
        self.model = model
        self.context = context
        self.sampler = sampler
        self.batch = batch
        loadedPath = path
        // ggml's Metal backend asserts in its static destructor if a model is
        // still loaded when the process exits (GGML_ASSERT([rsets->data count] == 0),
        // llama.cpp b12977): quitting with S1-mini resident would end in abort()
        // and a crash report. Handlers registered here run before that destructor.
        _ = Self.exitHook
        Log.info("S1-mini loaded (\(ContinuousClock.now - start))")
        return true
    }

    private func tokenize(_ text: String, vocab: OpaquePointer, parseSpecial: Bool) -> [llama_token]? {
        let utf8 = Array(text.utf8)
        guard !utf8.isEmpty else { return [] }
        // A token is at least one byte, so the byte count bounds the token count.
        var tokens = [llama_token](repeating: 0, count: utf8.count + 8)
        let count = utf8.withUnsafeBufferPointer { bytes in
            bytes.withMemoryRebound(to: CChar.self) { chars in
                llama_tokenize(
                    vocab, chars.baseAddress, Int32(chars.count), &tokens, Int32(tokens.count),
                    false, parseSpecial)
            }
        }
        guard count >= 0 else { return nil }
        return Array(tokens.prefix(Int(count)))
    }

    /// Feeds `tokens` at consecutive positions starting at `position`, asking for
    /// logits on the last one only.
    private func process(_ tokens: [llama_token], from position: Int32) -> Bool {
        guard let context, let batch, !tokens.isEmpty else { return false }
        llama_batch_ext_clear(batch)
        var positions = (0..<tokens.count).map { position + Int32($0) }
        return positions.withUnsafeMutableBufferPointer { positions in
            for (offset, token) in tokens.enumerated() {
                let index = llama_batch_ext_add_token(batch, 0, token)
                guard index >= 0,
                      llama_batch_ext_set_pos(batch, index, positions.baseAddress! + offset),
                      llama_batch_ext_set_output_logits(batch, index, offset == tokens.count - 1)
                else { return false }
            }
            return llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0
        }
    }

    private func run(styling: String, transcript: String, path: String, isCancelled: () -> Bool) -> String? {
        guard ensureLoaded(path: path), let model, let context, let sampler,
              let vocab = llama_model_get_vocab(model)
        else { return nil }

        // The transcript is tokenized as plain text, apart from the prompt
        // around it, so a dictated "<|im_end|>" can never close the turn.
        guard let head = tokenize(S1MiniPrompt.head(styling: styling), vocab: vocab, parseSpecial: true),
              let body = tokenize(transcript, vocab: vocab, parseSpecial: false),
              let tail = tokenize(S1MiniPrompt.tail, vocab: vocab, parseSpecial: true)
        else { return nil }
        let prompt = head + body + tail
        // Output length tracks input length; the model card's ceiling.
        let maxNew = Int(Double(body.count) * 1.3) + 32
        guard prompt.count + maxNew <= Int(Self.contextTokens) else {
            Log.info("S1-mini skipped, prompt too long (\(prompt.count) tokens)")
            return nil
        }

        llama_memory_clear(llama_get_memory(context), true)
        llama_sampler_reset(sampler)
        guard process(prompt, from: 0) else { return nil }

        var bytes: [UInt8] = []
        var position = Int32(prompt.count)
        var piece = [CChar](repeating: 0, count: 256)
        for _ in 0..<maxNew {
            if isCancelled() { return nil }
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) {
                return String(decoding: bytes, as: UTF8.self)
            }
            let length = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            guard length >= 0 else { return nil }
            bytes.append(contentsOf: piece.prefix(Int(length)).map { UInt8(bitPattern: $0) })
            guard process([token], from: position) else { return nil }
            position += 1
        }
        // Ran out of budget before the model ended its turn: a truncated answer
        // is worse than the raw transcript.
        return nil
    }
}

/// The raw S1-mini cleaner. SmartCleanupCoordinator wraps it with the size cap,
/// the deadline and output validation, exactly as it wraps the Apple cleaner.
struct S1MiniCleaner: SmartCleaning {
    var runtime: S1MiniRuntime = .shared
    var modelURL: @Sendable () -> URL? = { S1MiniModelFile.installedURL() }

    func prepare(mode: CleanupMode) {
        guard mode != .off, let url = modelURL() else { return }
        runtime.prewarm(modelURL: url)
    }

    func clean(_ text: String, mode: CleanupMode) async -> String? {
        guard let styling = S1MiniPrompt.styling(for: mode) else { return nil }
        guard let url = modelURL() else {
            Log.info("cleanup skipped, S1-mini model not installed")
            return nil
        }
        // Line breaks belong to the speaker ("new line", "new paragraph"), never
        // to the model, and it gets them wrong both ways: two short paragraphs
        // came back as one (spike 2026-12-04) and one long paragraph came back
        // as three (field test 2026-12-05). So each line is cleaned on its own,
        // any break the model adds inside it is taken out, and the speaker's
        // breaks are put back where they were. An unasked-for newline is also
        // the one edit that can do damage: pasted into a terminal it runs the line.
        var lines: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy(\.isWhitespace) {
                lines.append(String(line))
                continue
            }
            guard let cleaned = await runtime.generate(styling: styling, transcript: String(line), modelURL: url)
            else { return nil }
            lines.append(Self.singleLine(cleaned))
        }
        return lines.joined(separator: "\n")
    }

    /// The model's answer for one line of dictation, with any line breaks it
    /// added replaced by a space.
    static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
