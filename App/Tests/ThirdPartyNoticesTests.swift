import XCTest
@testable import Internos

final class ThirdPartyNoticesTests: XCTestCase {
    /// Every embedded third-party component must be named, with its copyright
    /// line, in what the About panel shows. Sparkle shipped without one from
    /// 2.1.0 to 3.0.0.
    func testAboutCreditsCarryEveryEmbeddedComponent() {
        let credits = ThirdPartyNotices.aboutCredits
        for expected in [
            "VarCon", "Copyright 2000-2019 by Kevin Atkinson", "Copyright 1993, Geoff Kuenning",
            "S1-mini by Superwhisper", "Copyright 2024 Alibaba Cloud",
            "llama.cpp", "The ggml authors",
            "Sparkle", "Copyright (c) 2006-2013 Andy Matuschak.", "Copyright 2003-2005 Colin Percival",
            "Copyright (c) 2008-2010 Yuta Mori", "Copyright (c) 2015 Orson Peters", "Copyright (c) 2011 Mark Hamlin.",
        ] {
            XCTAssertTrue(credits.contains(expected), "About credits lost \"\(expected)\"")
        }
    }

    /// The credits box wraps to its own width (265 pt), so a notice stored with
    /// hard line breaks inside a sentence wraps twice. A line that ends in a
    /// comma or continues in lower case is the tell.
    func testNoticesAreNotHardWrapped() {
        let lines = ThirdPartyNotices.aboutCredits.components(separatedBy: "\n")
        for (line, next) in zip(lines, lines.dropFirst()) where !line.isEmpty && !next.isEmpty {
            XCTAssertFalse(line.hasSuffix(","), "hard-wrapped line: \(line)")
            XCTAssertFalse(next.first?.isLowercase ?? false, "hard-wrapped line: \(line)")
        }
    }
}
