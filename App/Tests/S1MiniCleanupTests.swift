// The S1-mini engine without the model: prompt shape, the per-engine validation
// rules, pipeline routing, and model-file installation. The model itself is
// exercised by LiveS1MiniCleanupTests (opt-in).

import CryptoKit
import XCTest
@testable import Internos

final class S1MiniPromptTests: XCTestCase {
    /// The model was trained on this exact text; a reworded prompt garbles output.
    func testPromptMatchesTheModelCard() {
        XCTAssertEqual(
            S1MiniPrompt.head(styling: "semi-formal"),
            "<|im_start|>system\nYou are a text normalizer for speech-to-text transcripts. The input begins "
                + "with a control line specifying the styling, structure, and context settings; clean the "
                + "transcript to match those settings and output only the cleaned text.<|im_end|>\n"
                + "<|im_start|>user\n[Styling: semi-formal] [Structure: prose] [Context: general]\n")
        // Two newlines inside the empty think block and two after it.
        XCTAssertEqual(S1MiniPrompt.tail, "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n")
    }

    func testLevelsMapToTrainedRegisters() {
        XCTAssertNil(S1MiniPrompt.styling(for: .off))
        XCTAssertEqual(S1MiniPrompt.styling(for: .light), "semi-formal")
        XCTAssertEqual(S1MiniPrompt.styling(for: .polished), "formal")
    }

    /// The license's naming clause: this exact name and capitalization.
    /// Field test 2026-12-05: one dictated paragraph came back as three. Line
    /// breaks are the speaker's to add, so the model's are taken out.
    func testLineBreaksTheModelAddsAreRemoved() {
        XCTAssertEqual(S1MiniCleaner.singleLine("One.\n\nTwo.\nThree."), "One. Two. Three.")
        XCTAssertEqual(S1MiniCleaner.singleLine("  One. \r\n \n Two.  "), "One. Two.")
        XCTAssertEqual(S1MiniCleaner.singleLine("No breaks here."), "No breaks here.")
        XCTAssertEqual(S1MiniCleaner.singleLine("\n"), "")
    }

    func testEngineLabelCarriesTheRequiredName() {
        XCTAssertEqual(CleanupEngine.s1mini.label, "S1-mini by Superwhisper")
    }
}

final class NormalizerValidationTests: XCTestCase {
    private func accepted(_ output: String, from input: String) -> String? {
        SmartCleanupCoordinator.validate(output, input: input, as: .s1mini)
    }

    /// Real S1-mini answers from the 2026-12-04 spike that the Apple engine's
    /// word-overlap rule rejects: the whole point of the second profile.
    func testFormattedNumbersAreAccepted() {
        let pairs = [
            ("twenty three thousand four hundred and fifty dollars", "$23,450"),
            ("three fifteen p m", "3:15pm."),
            ("five five five zero one four two", "5550142"),
            ("march third twenty twenty six", "March 3rd, 2026."),
            ("two thousand twenty six", "2026"),
            ("nineteen ninety nine", "1999."),
            ("example dot com slash docs", "example.com/docs."),
            ("my email is tim underscore k at example dot org", "My email is tim_k@example.org."),
            ("we shipped version two point four point one yesterday", "We shipped version 2.4.1 yesterday."),
            ("about forty percent of the three hundred users opted in", "About 40% of the 300 users opted in."),
            ("forty two percent", "Forty-two percent."),
        ]
        for (input, output) in pairs {
            XCTAssertNotNil(accepted(output, from: input), "\(input) → \(output)")
        }
    }

    /// The difference between the profiles, pinned: the Apple engine must keep
    /// numbers as spoken, so a digit-only answer shares no words with its input.
    func testTheAppleProfileStillRejectsARewrittenNumber() {
        XCTAssertNil(SmartCleanupCoordinator.validate(
            "$23,450", input: "twenty three thousand four hundred and fifty dollars"))
        XCTAssertNil(SmartCleanupCoordinator.validate("3:15pm.", input: "three fifteen p m"))
    }

    func testRegistersMayRewriteContractions() {
        XCTAssertNotNil(accepted(
            "I cannot make it, and I do not think she will come either.",
            from: "I can't make it and I don't think she'll come either"))
        XCTAssertNotNil(accepted(
            "I'm going to be late. There's a cute dog outside. I can't just walk past him.",
            from: "hmm im gonna be late theres a cute dog outside i cant just walk past him"))
        // The recognizer writes ’ where the model writes '.
        XCTAssertNotNil(accepted("I don't know.", from: "I don\u{2019}t know"))
    }

    func testVerbatimTechnicalTokensAreAccepted() {
        let text = "Set maxInputLength to 500 in SmartCleanup.swift and rerun swift test."
        XCTAssertNotNil(accepted(text, from: text))
        XCTAssertNotNil(accepted(
            "Run kubectl get pods and then open https://example.com/status to check.",
            from: "run kubectl get pods and then open https://example.com/status to check"))
    }

    func testDigitsTheSpeakerNeverSaidAreRejected() {
        XCTAssertNil(accepted("Call me later about invoice 4471.", from: "call me later about the invoice"))
    }

    /// Live test 2026-12-05, formal register: "point 1 is that node 1" came back
    /// as "Point 0.1 is that node 1".
    func testADigitThatWasNotInTheInputIsRejectedWhenNoNumberWasSpoken() {
        XCTAssertNil(accepted(
            "Point 0.1 is that node 1 ran out of disk.", from: "um point 1 is that node 1 ran out of disk"))
        XCTAssertNotNil(accepted(
            "Point 1 is that node 1 ran out of disk.", from: "um point 1 is that node 1 ran out of disk"))
        // Reformatting digits that were there is fine.
        XCTAssertNotNil(accepted(
            "The disk is at 87%, and we have 412 gigabytes left on node 3.",
            from: "the disk is at 87 percent and we have 412 gigabytes left on node 3"))
    }

    /// Field test 2026-12-05 (M2 Air): the recognizer formats a good deal before
    /// the model sees the text ("Jane.do at example.com", "330 p.m.", "12%"), so
    /// the spoken names the address and digit rules look for are often absent.
    /// The whole cleanup of a 754-character dictation was thrown away over it.
    func testRecognizerFormattedInputIsAccepted() {
        let pairs = [
            ("Can you send the updated spreadsheet to Jane.do at example.com before 330 p.m. tomorrow?",
             "Can you send the updated spreadsheet to jane.do@example.com before 3:30pm tomorrow?"),
            ("It's now at example.com slash orders.", "It's now at example.com/orders."),
            ("The call is at 1045 a.m. on the 3rd.", "The call is at 10:45am on the 3rd."),
            ("I think we can cover it if we push the monitor order to January 15th.",
             "I think we can cover it if we push the monitor order to January 15."),
        ]
        for (input, output) in pairs {
            XCTAssertNotNil(accepted(output, from: input), "\(input) → \(output)")
        }
        XCTAssertNotNil(accepted(Self.fieldOutput, from: Self.fieldInput))
    }

    /// The same shapes with something the speaker never said slipped in.
    func testRecognizerFormattedInputStillGuardsAddressesAndDigits() {
        // A dotted name that was not in the input, with no "dot" spoken.
        XCTAssertNil(accepted(
            "Send it to jane.doe@example.com.", from: "Send it to Jane.do at example.com."))
        XCTAssertNil(accepted("It's now at orders.example.com.", from: "It's now at example.com slash orders."))
        // Regrouped digits must be the same digits.
        XCTAssertNil(accepted("Come by before 3:45pm tomorrow.", from: "Come by before 330 p.m. tomorrow."))
        XCTAssertNil(accepted("Come by before 13:30 tomorrow.", from: "Come by before 330 p.m. tomorrow."))
    }

    static let fieldInput = "Um, so I wanted to follow up on the budget meeting from Tuesday, actually Wednesday. "
        + "The total for the new laptops came to $23,450, which is about 12% over what we planned. "
        + "I think we can cover it if we push the monitor order to January 15th. "
        + "Can you send the updated spreadsheet to Jane.do at example.com before 330 p.m. tomorrow? "
        + "Also, you know, the vendor portal moved. It's now at example.com slash orders. "
        + "We have 42 people starting in the 1st quarter. So we need the 1st 20 machines by the end of this month. "
        + "I mean, if shipping slips again, we should just buy them locally. And one more thing. "
        + "The warranty on the old ones runs out on March 3rd, so let's not wait on that. "
        + "Let me know what you think and I'll put it on the agenda for Friday at 10."
    static let fieldOutput = "So I wanted to follow up on the budget meeting from Wednesday. "
        + "The total for the new laptops came to $23,450, which is about 12% over what we planned. "
        + "I think we can cover it if we push the monitor order to January 15. "
        + "Can you send the updated spreadsheet to jane.do@example.com before 3:30pm tomorrow? "
        + "Also, the vendor portal moved. It's now at example.com/orders. "
        + "We have 42 people starting in the 1st quarter, so we need the first 20 machines by the end of this month. "
        + "If shipping slips again, we should just buy them locally. "
        + "And one more thing, the warranty on the old ones runs out on March 3rd, so let's not wait on that. "
        + "Let me know what you think, and I'll put it on the agenda for Friday at 10."

    func testAnAddressTheSpeakerNeverSpelledIsRejected() {
        XCTAssertNil(accepted("Send it to jane@example.com.", from: "send it to jane"))
        // "at" alone does not license a dot or a slash.
        XCTAssertNil(accepted("Meet at example.com/office.", from: "meet at the example office"))
    }

    /// Spike 2026-12-04: a spoken IP address came back as "192.168...1.".
    func testGarbledNumberIsRejected() {
        XCTAssertNil(accepted(
            "The gateway is 192.168...1.",
            from: "the gateway is one ninety two dot one sixty eight dot one dot one"))
    }

    func testAReplyIsRejected() {
        let input = "can you summarize the quarterly report for me and send it to the team before friday"
        XCTAssertNil(accepted("Sure, here is a short summary of what you asked for.", from: input))
    }

    func testDroppingMostOfTheSpeechIsRejected() {
        let input = (1...12).map { "the release notes for sprint \($0) are ready" }.joined(separator: " and ")
        XCTAssertNil(accepted("The release notes are ready.", from: input))
    }

    func testSharedRulesStillApply() {
        // Empty stays a soft failure: the pipeline's filler stripper handles "um uh".
        XCTAssertNil(accepted("", from: "um uh"))
        // A link the speaker never said.
        XCTAssertNil(accepted("See https://example.com for details.", from: "see example for details"))
        // A question stays a question.
        XCTAssertNil(accepted("The deploy window closes at noon.", from: "when does the deploy window close"))
        XCTAssertEqual(accepted("When does the deploy window close?", from: "when does the deploy window close"),
                       "When does the deploy window close?")
    }

    /// "I cannot" is the formal register at work, not a refusal.
    func testRefusalMarkersBelongToTheAppleProfileOnly() {
        XCTAssertNotNil(accepted("I cannot attend on Friday.", from: "I can't attend on Friday"))
        XCTAssertNil(SmartCleanupCoordinator.validate("I cannot attend on Friday.", input: "I can't attend on Friday"))
    }
}

final class CleanupEngineRoutingTests: XCTestCase {
    private final class TrackingCleaner: SmartCleaning, @unchecked Sendable {
        private let lock = NSLock()
        private var _inputs: [String] = []
        private var _prepared: [CleanupMode] = []
        var inputs: [String] { lock.withLock { _inputs } }
        var prepared: [CleanupMode] { lock.withLock { _prepared } }
        let output: String?
        init(output: String?) { self.output = output }
        func clean(_ text: String, mode: CleanupMode) async -> String? {
            lock.withLock { _inputs.append(text) }
            return output
        }
        func prepare(mode: CleanupMode) { lock.withLock { _prepared.append(mode) } }
    }

    private func settings(_ engine: CleanupEngine, mode: CleanupMode = .light) -> ProcessingSettings {
        var settings = ProcessingSettings()
        settings.cleanupMode = mode
        settings.cleanupEngine = engine
        return settings
    }

    func testEachEngineGetsOnlyItsOwnUtterances() async {
        let apple = TrackingCleaner(output: "From Apple.")
        let s1 = TrackingCleaner(output: "From S1.")
        let pipeline = TranscriptPipeline(cleaner: apple, s1Cleaner: s1)

        let first = await pipeline.process("um hello", settings: settings(.s1mini))
        XCTAssertEqual(first.final, "From S1.")
        XCTAssertTrue(apple.inputs.isEmpty)

        let second = await pipeline.process("um hello", settings: settings(.apple))
        XCTAssertEqual(second.final, "From Apple.")
        XCTAssertEqual(s1.inputs.count, 1)
    }

    /// S1-mini chosen but unusable (no model file) must not quietly send the text
    /// to the other model: the user picked which model sees their dictation.
    func testAMissingEngineFallsBackToFillerStrippingNotTheOtherModel() async {
        let apple = TrackingCleaner(output: "From Apple.")
        let pipeline = TranscriptPipeline(cleaner: apple, s1Cleaner: TrackingCleaner(output: nil))
        let result = await pipeline.process("um hello there", settings: settings(.s1mini))
        XCTAssertEqual(result.final, "hello there")
        XCTAssertTrue(apple.inputs.isEmpty)

        let none = TranscriptPipeline(cleaner: apple, s1Cleaner: nil)
        let bare = await none.process("um hello there", settings: settings(.s1mini))
        XCTAssertEqual(bare.final, "hello there")
        XCTAssertTrue(apple.inputs.isEmpty)
    }

    func testPrepareReachesOnlyTheChosenEngineAndNeverWhenOff() {
        let apple = TrackingCleaner(output: nil)
        let s1 = TrackingCleaner(output: nil)
        let pipeline = TranscriptPipeline(
            cleaner: SmartCleanupCoordinator(cleaner: apple),
            s1Cleaner: SmartCleanupCoordinator(cleaner: s1, profile: .s1mini))

        pipeline.prepare(settings: settings(.s1mini, mode: .off))
        XCTAssertTrue(s1.prepared.isEmpty)
        pipeline.prepare(settings: settings(.s1mini, mode: .polished))
        XCTAssertEqual(s1.prepared, [.polished])
        XCTAssertTrue(apple.prepared.isEmpty)
    }

    /// The S1-mini deadline grows faster with length: its cap is four times the
    /// Apple engine's and an M2 needs about 2.4 ms per character.
    func testEachProfileHasItsOwnDeadlineSlope() {
        let text = String(repeating: "a", count: 1000)
        let apple = SmartCleanupCoordinator(cleaner: TrackingCleaner(output: text))
        let s1 = SmartCleanupCoordinator(cleaner: TrackingCleaner(output: text), profile: .s1mini)
        XCTAssertEqual(apple.limit(for: text), .seconds(4))
        XCTAssertEqual(s1.limit(for: text), .seconds(5))
    }

    func testEachProfileHasItsOwnInputCap() async {
        let text = String(repeating: "word ", count: 160) // 800 characters
        let apple = TrackingCleaner(output: text)
        let s1 = TrackingCleaner(output: text)
        _ = await SmartCleanupCoordinator(cleaner: apple).clean(text, mode: .light)
        _ = await SmartCleanupCoordinator(cleaner: s1, profile: .s1mini).clean(text, mode: .light)
        XCTAssertTrue(apple.inputs.isEmpty, "over the Apple cap")
        XCTAssertEqual(s1.inputs.count, 1, "under the S1-mini cap")

        let tooLong = String(repeating: "a", count: CleanupProfile.s1mini.maxInputLength + 1)
        _ = await SmartCleanupCoordinator(cleaner: s1, profile: .s1mini).clean(tooLong, mode: .light)
        XCTAssertEqual(s1.inputs.count, 1)
    }
}

final class S1MiniModelInstallTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("s1-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func stage(_ contents: Data) throws -> URL {
        let url = folder.appendingPathComponent(".staged-\(UUID().uuidString).tmp")
        try contents.write(to: url)
        return url
    }

    private func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func testAMatchingFileIsInstalledPrivately() throws {
        let data = Data("model bytes".utf8)
        let destination = folder.appendingPathComponent("model.gguf")
        let staged = try stage(data)
        try S1MiniModelStore.install(
            staged: staged, at: destination, expectedSHA256: hash(data).uppercased(), expectedSize: Int64(data.count))
        XCTAssertEqual(try Data(contentsOf: destination), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: destination.path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue, 0o600)
    }

    func testAWrongChecksumInstallsNothingAndKeepsTheExistingFile() throws {
        let destination = folder.appendingPathComponent("model.gguf")
        try Data("good".utf8).write(to: destination)
        let tampered = Data("evil".utf8)
        let staged = try stage(tampered)
        XCTAssertThrowsError(try S1MiniModelStore.install(
            staged: staged, at: destination, expectedSHA256: hash(Data("good".utf8)), expectedSize: Int64(tampered.count))
        ) { XCTAssertEqual($0 as? S1MiniModelStore.InstallError, .wrongChecksum) }
        XCTAssertEqual(try Data(contentsOf: destination), Data("good".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path), "a rejected download is deleted")
    }

    func testATruncatedDownloadIsRejectedBeforeHashing() throws {
        let data = Data("partial".utf8)
        let destination = folder.appendingPathComponent("model.gguf")
        let staged = try stage(data)
        XCTAssertThrowsError(try S1MiniModelStore.install(
            staged: staged, at: destination, expectedSHA256: hash(data), expectedSize: 999)
        ) { XCTAssertEqual($0 as? S1MiniModelStore.InstallError, .wrongSize) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    /// A file of the wrong size is not "installed": the runtime never opens it.
    func testOnlyAFullSizeFileCountsAsInstalled() throws {
        let url = folder.appendingPathComponent(S1MiniModelFile.fileName)
        XCTAssertNil(S1MiniModelFile.installedURL(at: url))
        try Data("short".utf8).write(to: url)
        XCTAssertNil(S1MiniModelFile.installedURL(at: url))
    }

    func testThePinNamesAnImmutableRevision() {
        XCTAssertEqual(S1MiniModelFile.commit.count, 40)
        XCTAssertEqual(S1MiniModelFile.sha256.count, 64)
        XCTAssertTrue(S1MiniModelFile.downloadURL.absoluteString.contains("/resolve/\(S1MiniModelFile.commit)/"))
        XCTAssertEqual(S1MiniModelFile.downloadURL.scheme, "https")
    }
}
