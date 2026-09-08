import XCTest
@testable import MeetingCore

final class AnswerAPITests: XCTestCase {
    func testSystemOutputDoesNotRequireMicrophone() {
        let permissions = CapturePermissions(systemAudio: true, microphone: .denied)
        XCTAssertTrue(permissions.allows(.system))
        XCTAssertFalse(permissions.allows(.both))
        XCTAssertFalse(permissions.allows(.microphone))
        let micOnly = CapturePermissions(systemAudio: false, microphone: .granted)
        XCTAssertTrue(micOnly.allows(.microphone))
        XCTAssertFalse(micOnly.allows(.system))
        XCTAssertFalse(micOnly.allows(.both))
    }

    func testNegativePreflightDoesNotBlockActualSystemCapture() {
        var permissions = CapturePermissions(systemAudio: false, microphone: .denied)
        XCTAssertEqual(permissions.systemAudioState, .unchecked)
        XCTAssertTrue(permissions.canAttemptCapture(.system))
        XCTAssertFalse(permissions.canAttemptCapture(.both))
        permissions.systemAudioState = .denied
        XCTAssertTrue(permissions.canAttemptCapture(.system), "A retry after granting access must reach the capture API")
        permissions.microphone = .notDetermined
        XCTAssertTrue(permissions.canAttemptCapture(.both))
    }

    func testStreamFailureDoesNotBecomePermissionDenial() {
        let domain = "com.apple.ScreenCaptureKit.SCStreamErrorDomain"
        XCTAssertTrue(SystemAudioFailure.isPermissionDenied(domain: domain, code: -3801))
        XCTAssertFalse(SystemAudioFailure.isPermissionDenied(domain: domain, code: -3802))
        XCTAssertFalse(SystemAudioFailure.isPermissionDenied(domain: domain, code: -3818))
        XCTAssertFalse(SystemAudioFailure.isPermissionDenied(domain: "DifferentError", code: -3801))
    }

    func testCustomEndpointPathsAndQueriesArePreserved() throws {
        let cases: [(String, String)] = [
            ("http://localhost:1234", "http://localhost:1234/v1/chat/completions"),
            ("https://example.test/api/v1/", "https://example.test/api/v1/chat/completions"),
            ("https://example.test/v1/chat/completions", "https://example.test/v1/chat/completions"),
            ("https://example.test/custom/answer?version=2", "https://example.test/custom/answer?version=2")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(try APIConfiguration(url: input, model: "custom-model").endpoint().absoluteString, expected)
        }
        XCTAssertEqual(try APIConfiguration(url: "https://example.test/v1", format: .responses,
            model: "custom").endpoint().absoluteString, "https://example.test/v1/responses")
        XCTAssertThrowsError(try APIConfiguration(url: "https://example.test/v1/responses", model: "custom").validate())
    }

    func testLocalServerDoesNotReceiveEmptyAuthorizationOrProviderDefaults() throws {
        let request = try APIConfiguration(url: "http://127.0.0.1:1234/v1", model: "my-model").request(input: "Реплика")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "my-model")
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual((body["messages"] as? [[String: String]])?.last?["content"], "Реплика")
        XCTAssertNil(body["input"])
    }

    func testResponsesAndScopedBearerCredential() throws {
        let config = APIConfiguration(url: "https://example.test:8443/proxy/v1", format: .responses,
            model: "my-model", key: " test-key ")
        let request = try config.request(input: "Вопрос")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(config.credentialScope, "https://example.test:8443")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        XCTAssertEqual(body["input"] as? String, "Вопрос")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertNil(body["messages"])
        XCTAssertNotEqual(config.credentialScope, APIConfiguration(url: "https://another.test/v1", model: "").credentialScope)
    }

    func testServerDefaultDoesNotSendReasoningParameters() throws {
        for format in APIFormat.allCases {
            let configuration = APIConfiguration(url: "https://custom.example/v1", format: format, model: "existing-model")
            let request = try configuration.request(input: "Вопрос")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            XCTAssertNil(body["reasoning_effort"])
            XCTAssertNil(body["reasoning"])
            XCTAssertEqual(configuration.reasoningEffort, .serverDefault)
            if format == .responses { XCTAssertEqual(body["max_output_tokens"] as? Int, 800) }
        }
    }

    func testReasoningLevelsUseTheSelectedProtocolIncludingExplicitNone() throws {
        for format in APIFormat.allCases {
            for effort in ReasoningEffort.allCases where effort != .serverDefault {
                let configuration = APIConfiguration(url: "http://localhost:1234/custom?api=2", format: format,
                    model: "custom-reasoning-model", reasoningEffort: effort)
                let request = try configuration.request(input: "Вопрос")
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
                XCTAssertEqual(request.url?.absoluteString, "http://localhost:1234/custom?api=2")
                XCTAssertEqual(body["model"] as? String, "custom-reasoning-model")
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                if format == .chatCompletions {
                    XCTAssertEqual(body["reasoning_effort"] as? String, effort.rawValue)
                    XCTAssertNil(body["reasoning"])
                } else {
                    XCTAssertEqual(body["reasoning"] as? [String: String], ["effort": effort.rawValue])
                    XCTAssertNil(body["reasoning_effort"])
                    XCTAssertEqual(body["store"] as? Bool, false)
                    if effort == .none {
                        XCTAssertEqual(body["max_output_tokens"] as? Int, 800)
                    } else {
                        XCTAssertNil(body["max_output_tokens"], "The short-answer cap must not exhaust reasoning before any answer is produced")
                    }
                }
            }
        }
    }

    func testReasoningStreamEventsDoNotAppearAsTheFinalAnswer() throws {
        let chat = try AnswerStreamDecoder.decode(
            #"{"choices":[{"index":0,"delta":{"reasoning_content":"SERVICE_EVENT"},"finish_reason":null}]}"#,
            format: .chatCompletions)
        let responses = try AnswerStreamDecoder.decode(
            #"{"type":"response.reasoning_summary_text.delta","delta":"SERVICE_EVENT"}"#, format: .responses)
        for event in [chat, responses] {
            XCTAssertEqual(event.text, "")
            XCTAssertFalse(event.completed)
            XCTAssertNil(event.failure)
        }
    }

    func testInvalidConnectionIsRejectedBeforeSending() {
        for url in ["", "example.test", "file:///tmp/test", "https://user:password@example.test/v1", "https://example.test/#fragment"] {
            XCTAssertThrowsError(try APIConfiguration(url: url, model: "model").validate())
        }
        XCTAssertThrowsError(try APIConfiguration(url: "http://localhost:1234/v1", model: "").validate())
        XCTAssertThrowsError(try APIConfiguration(url: "http://localhost:1234/v1", model: "a", key: "key\ninjected").validate())
    }

    func testChatDeltasCompletionAndIncompleteAnswers() throws {
        let delta = try AnswerStreamDecoder.decode(#"{"choices":[{"index":0,"delta":{"content":"Ответ"},"finish_reason":null}]}"#, format: .chatCompletions)
        XCTAssertEqual(delta.text, "Ответ"); XCTAssertFalse(delta.completed)
        let end = try AnswerStreamDecoder.decode(#"{"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#, format: .chatCompletions)
        XCTAssertTrue(end.completed)
        let truncated = try AnswerStreamDecoder.decode(#"{"choices":[{"index":0,"delta":{"content":"Часть"},"finish_reason":"length"}]}"#, format: .chatCompletions)
        XCTAssertEqual(truncated.text, "Часть"); XCTAssertNotNil(truncated.failure)
        XCTAssertFalse(truncated.completed)
        XCTAssertTrue(try AnswerStreamDecoder.decode("[DONE]", format: .chatCompletions).completed)
        XCTAssertFalse(try AnswerStreamDecoder.decode("[DONE]", format: .responses).completed)
    }

    func testResponsesStreamingAndNonStreamingJSON() throws {
        let delta = try AnswerStreamDecoder.decode(#"{"type":"response.output_text.delta","delta":"Да"}"#, format: .responses)
        XCTAssertEqual(delta.text, "Да")
        XCTAssertTrue(try AnswerStreamDecoder.decode(#"{"type":"response.completed"}"#, format: .responses).completed)
        XCTAssertNotNil(try AnswerStreamDecoder.decode(#"{"type":"response.incomplete"}"#, format: .responses).failure)
        let complete = try AnswerStreamDecoder.decode(#"{"status":"completed","output":[{"content":[{"type":"output_text","text":"Готово"}]}]}"#, format: .responses)
        XCTAssertEqual(complete.text, "Готово"); XCTAssertTrue(complete.completed)
        let chat = try AnswerStreamDecoder.decode(#"{"choices":[{"message":{"content":"Готово"},"finish_reason":"stop"}]}"#, format: .chatCompletions)
        XCTAssertEqual(chat.text, "Готово"); XCTAssertTrue(chat.completed)
    }

    func testSSEFinalEventIsNotLostWithoutTrailingBlankLine() {
        var parser = SSEParser()
        XCTAssertNil(parser.append(line: "data: [DONE]"))
        XCTAssertEqual(parser.finish(), "[DONE]")
        XCTAssertNil(parser.finish())
    }

    func testSSEBytesPreserveEmptyLinesAndSplitUTF8() throws {
        for newline in ["\n", "\r\n", "\r"] {
            var parser = SSEByteParser()
            var events: [String] = []
            let input = "\u{feff}data: Привет\(newline)\(newline): comment\(newline)data: мир\(newline)\(newline)data: [DONE]"
            for byte in input.utf8 {
                if let event = try parser.append(byte) { events.append(event) }
            }
            if let event = try parser.finish() { events.append(event) }
            XCTAssertEqual(events, ["Привет", "мир", "[DONE]"])
        }
    }
}
