import XCTest
@testable import AirlockCore

/// Editing a JSON file's text in place — see `JSONTextEdit`. Whatever the
/// edit, the result must mean exactly the new value; where it can, it keeps
/// every byte that did not need to change.
final class JSONTextEditTests: XCTestCase {
    private func edit(_ text: String, _ change: (inout [String: Any]) -> Void,
                      file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let before = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        var after = before
        change(&after)
        let bytes = try JSONTextEdit.apply(after, to: Array(text.utf8))
        let reread = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any],
                                   "not valid JSON:\n\(String(decoding: bytes, as: UTF8.self))", file: file, line: line)
        XCTAssertEqual(reread as NSDictionary, after as NSDictionary, "means something else", file: file, line: line)
        return String(decoding: bytes, as: UTF8.self)
    }

    func testNothingChangedIsTheSameBytes() throws {
        let text = "{ \"b\" :1.50, \"a\": [ 1,2 ] ,\"c\":\"\\u00e9\" }\n"
        XCTAssertEqual(try edit(text) { _ in }, text)
    }

    func testRemovingFirstMiddleAndLastMembers() throws {
        let text = "{\n  \"a\": 1,\n  \"b\": 2,\n  \"c\": 3\n}\n"
        XCTAssertEqual(try edit(text) { $0["a"] = nil }, "{\n  \"b\": 2,\n  \"c\": 3\n}\n")
        XCTAssertEqual(try edit(text) { $0["b"] = nil }, "{\n  \"a\": 1,\n  \"c\": 3\n}\n")
        XCTAssertEqual(try edit(text) { $0["c"] = nil }, "{\n  \"a\": 1,\n  \"b\": 2\n}\n")
        XCTAssertEqual(try edit(text) { $0["b"] = nil; $0["c"] = nil }, "{\n  \"a\": 1\n}\n")
        XCTAssertEqual(try edit(text) { $0["a"] = nil; $0["b"] = nil }, "{\n  \"c\": 3\n}\n")
        XCTAssertEqual(try edit(text) { $0 = [:] }, "{}\n")
    }

    func testAddingFollowsTheFilesOwnLayout() throws {
        XCTAssertEqual(try edit("{\n    \"a\": 1\n}") { $0["z"] = ["k": [1]] },
                       "{\n    \"a\": 1,\n    \"z\": {\n        \"k\": [\n            1\n        ]\n    }\n}")
        XCTAssertEqual(try edit("{\"a\":1,\"b\":2}") { $0["z"] = ["k": true] }, "{\"a\":1,\"b\":2,\"z\":{\"k\":true}}")
        XCTAssertEqual(try edit("{ \"a\": 1 }") { $0["z"] = "x/y" }, "{ \"a\": 1, \"z\": \"x/y\" }")
        XCTAssertEqual(try edit("{}") { $0["z"] = 1 }, "{\n  \"z\": 1\n}")
    }

    func testANestedEmptyObjectIsFilledAtItsOwnDepth() throws {
        let text = "{\n  \"hooks\": {},\n  \"a\": 1\n}"
        XCTAssertEqual(try edit(text) { $0["hooks"] = ["Stop": [1]] },
                       "{\n  \"hooks\": {\n    \"Stop\": [\n      1\n    ]\n  },\n  \"a\": 1\n}")
    }

    func testListsLoseItemsAndGainThemAtTheEnd() throws {
        let text = "{\"l\": [\n  \"a\",\n  \"b\",\n  \"c\"\n]}"
        XCTAssertEqual(try edit(text) { $0["l"] = ["a", "c", "d"] }, "{\"l\": [\n  \"a\",\n  \"c\",\n  \"d\"\n]}")
        // Reordered: still means the new list, even though nothing is kept tidy.
        _ = try edit(text) { $0["l"] = ["c", "b", "a"] }
    }

    func testAChangedValueIsReplacedInPlace() throws {
        let text = "{\"keep\": 0.1, \"s\": {\"c\": \"old\", \"p\": 0}}"
        XCTAssertEqual(try edit(text) {
            $0["s"] = ["c": "new", "p": 0]
        }, "{\"keep\": 0.1, \"s\": {\"c\": \"new\", \"p\": 0}}")
        XCTAssertEqual(try edit(text) { $0["keep"] = [1] }, "{\"keep\": [1], \"s\": {\"c\": \"old\", \"p\": 0}}")
    }

    func testEscapedKeysAreMatchedByWhatTheyMean() throws {
        let text = "{\"caf\\u00e9\": 1, \"b\": 2}"
        XCTAssertEqual(try edit(text) { $0["b"] = nil }, "{\"caf\\u00e9\": 1}")
    }

    func testAKeyWrittenTwiceIsStillCorrect() throws {
        _ = try edit("{\"a\": 1, \"a\": 2, \"b\": 3}") { $0["b"] = nil }
    }

    func testNoFileIsWrittenNewInClaudesStyle() throws {
        let bytes = try JSONTextEdit.apply(["b": 1, "a": ["x": "y"]], to: nil)
        XCTAssertEqual(String(decoding: bytes, as: UTF8.self), "{\n  \"a\": {\n    \"x\": \"y\"\n  },\n  \"b\": 1\n}\n")
    }
}
