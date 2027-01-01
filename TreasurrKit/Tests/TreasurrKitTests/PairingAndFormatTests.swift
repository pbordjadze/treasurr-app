import Foundation
import Testing
@testable import TreasurrKit

@Suite("Pairing links")
struct PairingTests {
    @Test func gatewayQRCode() throws {
        let url = try #require(URL(string: "treasurr://pair?url=https%3A%2F%2Fpablo.example.com%2Ftreasurr&code=ABCDE23456"))
        let link = try #require(PairingLink(url: url))
        #expect(link.baseURL.absoluteString == "https://pablo.example.com/treasurr")
        #expect(link.code == "ABCDE23456")
        #expect(link.host == "pablo.example.com")
    }

    @Test func scannedText() {
        let link = PairingLink(scanned: "  treasurr://pair?url=https://example.com/treasurr/&code=abcde-23456\n")
        #expect(link?.baseURL.absoluteString == "https://example.com/treasurr")
        #expect(link?.code == "ABCDE23456")
    }

    @Test(arguments: [
        "https://example.com/treasurr",                                   // not a pairing link
        "treasurr://pair?url=http%3A%2F%2Fexample.com&code=ABCDE23456",   // not HTTPS
        "treasurr://pair?url=https%3A%2F%2Fexample.com",                  // no code
        "treasurr://pair?code=ABCDE23456",                                // no server
        "treasurr://pair?url=https%3A%2F%2Fexample.com&code=ABCDE2345",   // code too short
        "treasurr://pair?url=https%3A%2F%2Fexample.com&code=ABCDE2345I",  // I isn't in the alphabet
        "treasurr://other?url=https%3A%2F%2Fexample.com&code=ABCDE23456", // wrong action
    ])
    func rejected(text: String) {
        #expect(PairingLink(scanned: text) == nil)
    }

    @Test func codes() {
        #expect(PairingLink.normalizeCode("abcde-23456") == "ABCDE23456")
        #expect(PairingLink.normalizeCode("ABCDE 23456") == "ABCDE23456")
        #expect(PairingLink.normalizeCode("ABCDE-2345O") == nil)
        #expect(PairingLink.normalizeCode("") == nil)
    }

    @Test func baseURLs() {
        #expect(PairingLink.validBaseURL("example.com/treasurr")?.absoluteString == "https://example.com/treasurr")
        #expect(PairingLink.validBaseURL("https://example.com/treasurr/")?.absoluteString == "https://example.com/treasurr")
        #expect(PairingLink.validBaseURL("http://example.com") == nil)
        #expect(PairingLink.validBaseURL("https://user:pw@example.com") == nil)
        #expect(PairingLink.validBaseURL("https://example.com/?x=1") == nil)
        #expect(PairingLink.validBaseURL("https://") == nil)
    }
}

@Suite("Formatting")
struct FormatTests {
    @Test func bytes() {
        #expect(Format.bytes(Int64(4_186_220_904_448)) == "4.19 TB")
        #expect(Format.speed(0) == "0 B/s")
        #expect(Format.speed(3_940_392).hasSuffix("MB/s"))
    }

    @Test func hours() {
        #expect(Format.hours(0.5) == "30 min")
        #expect(Format.hours(3.74) == "3.7 h")
        #expect(Format.hours(4.0) == "4 h")
        #expect(Format.hours(128.4) == "128 h")
    }

    @Test func percent() {
        #expect(Format.percent(1) == "100%")
        #expect(Format.percent(0.9993) == "99.93%")
        #expect(Format.percent(0.6977) == "70%")
    }

    @Test func timeLeft() {
        #expect(Format.timeLeft("00:12:31") == "12m")
        #expect(Format.timeLeft("01:04:10") == "1h 4m")
        #expect(Format.timeLeft("2.03:00:00") == "2d 3h")
        #expect(Format.timeLeft("00:00:09") == "9s")
        #expect(Format.timeLeft(nil) == nil)
        #expect(Format.timeLeft("soon") == nil)
    }
}
