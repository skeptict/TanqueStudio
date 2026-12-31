import XCTest
@testable import Tanque_Studio

final class LLMServiceURLTests: XCTestCase {

    func testBaseURLWithAVersionSuffixDoesNotDoubleIt() {
        XCTAssertEqual(
            LLMService.normalizedURL("http://127.0.0.1:3939/v1", path: "v1/chat/completions", provider: .ollama),
            "http://127.0.0.1:3939/v1/chat/completions")
        XCTAssertEqual(
            LLMService.normalizedURL("http://127.0.0.1:3939/v1/", path: "v1/models", provider: .ollama),
            "http://127.0.0.1:3939/v1/models")
    }

    func testPlainBaseURLIsUnchanged() {
        XCTAssertEqual(
            LLMService.normalizedURL("http://127.0.0.1:3939", path: "v1/models", provider: .ollama),
            "http://127.0.0.1:3939/v1/models")
    }

    func testBareHostStillGetsTheProviderPort() {
        XCTAssertEqual(
            LLMService.normalizedURL("192.168.1.2", path: "v1/models", provider: .ollama),
            "http://192.168.1.2:11434/v1/models")
    }

    func testAPathThatOnlyEndsInV1LettersIsLeftAlone() {
        XCTAssertEqual(
            LLMService.normalizedURL("http://host:8080/apiv1", path: "v1/models", provider: .lmStudio),
            "http://host:8080/apiv1/v1/models")
    }

    func testSplashBareHostGetsPort8000() {
        XCTAssertEqual(
            LLMService.normalizedURL("192.168.0.52", path: "v1/models", provider: .splash),
            "http://192.168.0.52:8000/v1/models")
        XCTAssertEqual(
            LLMService.normalizedURL(LLMProvider.splash.defaultBaseURL, path: "v1/chat/completions", provider: .splash),
            "http://127.0.0.1:8000/v1/chat/completions")
    }

    func testLocalCodeBareHostGetsPort11435() {
        XCTAssertEqual(
            LLMService.normalizedURL("192.168.0.52", path: "v1/models", provider: .localCode),
            "http://192.168.0.52:11435/v1/models")
        XCTAssertEqual(
            LLMService.normalizedURL(LLMProvider.localCode.defaultBaseURL, path: "v1/chat/completions", provider: .localCode),
            "http://127.0.0.1:11435/v1/chat/completions")
    }

    func testOnlyLocalCodeWaitsLongerByDefault() {
        XCTAssertEqual(LLMProvider.localCode.defaultTimeout, 180)
        for provider in LLMProvider.allCases where provider != .localCode {
            XCTAssertNil(provider.defaultTimeout, provider.rawValue)
        }
    }
}
