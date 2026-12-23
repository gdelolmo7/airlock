import XCTest
@testable import AirlockCore

private let epoch = Date(timeIntervalSince1970: 1_785_160_000)

private func bash(_ command: String) -> PermissionRequest {
    PermissionRequest(id: "1", toolName: "Bash", summary: "Run",
                      command: command, target: command, createdAt: epoch)
}

private func edit(_ path: String) -> PermissionRequest {
    PermissionRequest(id: "1", toolName: "Edit", summary: "Edit", target: path, createdAt: epoch)
}

final class RuleGeneralizerTests: XCTestCase {
    private func texts(_ request: PermissionRequest) -> [String] {
        RuleGeneralizer.candidates(for: request).map(\.text)
    }

    // MARK: - THE invariant

    /// A generalisation that fails to cover the very command you just approved
    /// is worse than the literal rule, because it looks like it worked and then
    /// asks you again. Nothing else here matters if this does not hold.
    func testEveryCandidateMatchesTheRequestItCameFrom() throws {
        let requests = [
            bash("git log --oneline -5"), bash("npm test"), bash("ls -la /tmp"),
            bash("swift build"), bash("npm run build --verbose"), bash("ls"),
            bash("echo hi && rm -rf /tmp/x"), bash("cat a.txt | grep b"),
            edit("/Users/g/proj/src/app.ts"), edit("/tmp/notes.md"),
            PermissionRequest(id: "1", toolName: "Read", summary: "Read", createdAt: epoch),
            // Characters a pattern reads as something else, and more than one line.
            bash("ls *.txt | wc -l"), bash("ls *.txt -la"), bash("grep -r \"a\\.b\" src"),
            bash("git status\n# now the diff\ngit diff"), bash("test [ -f x ] && echo y"),
            edit("/Users/g/proj/app/[slug]/page.tsx"), edit("/Users/g/proj/what?.md"),
            edit("/Users/g/proj/a*b/c.[ab]"),
        ]
        for request in requests {
            for candidate in RuleGeneralizer.candidates(for: request) {
                let rule = try PolicyRule(parsing: candidate.text)
                XCTAssertTrue(rule.matches(request),
                              "\(candidate.text) does not match \(PolicyRule.subject(of: request) ?? "-")")
            }
        }
    }

    /// A command of more than one line is as compound as one with `;` in it.
    /// Read after its newlines had become spaces, it was widened into
    /// `Bash(git status # now the diff git *)`.
    func testACommandOfSeveralLinesIsNotWidened() {
        let request = bash("git status\n# now the diff\ngit diff")
        XCTAssertEqual(texts(request), ["Bash(git status # now the diff git diff)"])
        XCTAssertTrue(RuleGeneralizer.recommended(for: request).isExact)
    }

    /// "Always" is these two steps: the recommended rule, written to the file.
    /// Whatever the command holds, the file still loads afterwards, the rules
    /// already in it still count, and the command is approved next time.
    func testTheRecommendedRuleSurvivesTheFileAndApprovesItsCommand() throws {
        let requests = [
            bash("npm test && npm run build # ci"), bash("git status\n# now the diff\ngit diff"),
            bash("echo \"a # b\" && true"), bash("echo 'it is' && true # \"quoted\""),
            bash("ls *.txt | wc -l"), bash("git log --oneline -5"),
            edit("/Users/g/proj/app/[slug]/page.tsx"), edit("/Users/g/proj/notes #1.md"),
        ]
        for request in requests {
            var document = PolicyDocument("allow:\n  - Read\ndeny:\n  - Bash(*production*)\n")
            let rule = RuleGeneralizer.recommended(for: request).text
            XCTAssertTrue(document.insert(rule, into: .allow), rule)
            let policy = try PolicyParser.parse(document.text)
            XCTAssertEqual(policy.allow.count, 2, rule)
            XCTAssertEqual(policy.deny.map(\.text), ["Bash(*production*)"], rule)
            XCTAssertTrue(document.contains(rule, in: .allow), rule)
            guard case .allow = PolicyEngine.evaluate(request, policy: policy) else {
                XCTFail("\(rule) does not approve the command it was written from"); continue
            }
            XCTAssertTrue(document.remove(rule, from: .allow), rule)
            XCTAssertEqual(try PolicyParser.parse(document.text).allow.map(\.text), ["Read"], rule)
        }
    }

    /// The `git diff` / `git diff *` pair in the starter template is there
    /// because fnmatch's `prefix *` needs a space and something after it. A
    /// ladder built without noticing that would offer rules that miss the exact
    /// command every time.
    func testTrailingWildcardStillNeedsArguments() throws {
        let rule = try PolicyRule(parsing: "Bash(git log *)")
        XCTAssertTrue(rule.matches(bash("git log --oneline")))
        XCTAssertFalse(rule.matches(bash("git log")))
        // Which is exactly why a prefix is never the whole command:
        XCTAssertFalse(texts(bash("git log")).contains("Bash(git log *)"))
    }

    // MARK: - Shell ladders

    func testSubcommandAndCommandLevels() {
        XCTAssertEqual(texts(bash("git log --oneline -5")),
                       ["Bash(git log --oneline -5)", "Bash(git log *)", "Bash(git *)"])
    }

    /// Flags describe this invocation, not a family of them, so the ladder stops
    /// before them.
    func testPrefixesStopAtTheFirstFlag() {
        XCTAssertEqual(texts(bash("ls -la /tmp")), ["Bash(ls -la /tmp)", "Bash(ls *)"])
    }

    func testTwoTokenCommandOffersOneLevel() {
        XCTAssertEqual(texts(bash("npm test")), ["Bash(npm test)", "Bash(npm *)"])
    }

    /// A program that runs, deletes or fetches whatever it is handed is never
    /// widened: "any `rm` command" is a rule for `rm -f -r ~`.
    func testProgramsThatRunAnythingAreNeverWidened() {
        for command in ["rm build/tmp.txt", "sh -c echo", "xargs rm", "python3 scripts/build.py",
                        "node index.js", "docker run --rm alpine", "curl https://example.com",
                        "/bin/rm a", "env FOO=1 make", "sudo ls"] {
            XCTAssertEqual(texts(bash(command)).count, 1, command)
        }
    }

    /// `ls` is already as general as `Bash(ls)` gets.
    func testSingleTokenHasNothingToWiden() {
        XCTAssertEqual(texts(bash("ls")), ["Bash(ls)"])
    }

    func testNarrowestFirst() {
        let candidates = RuleGeneralizer.candidates(for: bash("npm run build --verbose"))
        XCTAssertTrue(candidates[0].isExact)
        XCTAssertEqual(candidates.map(\.text).last, "Bash(npm *)")
    }

    // MARK: - Compound commands

    /// The subject is the whole line, so widening the first token of
    /// `echo hi && rm -rf /` would auto-approve anything appended to an echo.
    /// Only the literal rule is safe — and it will rarely match, which is the
    /// correct trade rather than a failure.
    func testCompoundCommandsAreNeverWidened() {
        for command in ["echo hi && ls", "cat a | grep b", "ls; rm x", "echo $(whoami)",
                        "ls > out.txt", "echo `date`"] {
            let candidates = RuleGeneralizer.candidates(for: bash(command))
            XCTAssertEqual(candidates.count, 1, "\(command) should offer only the exact rule")
            XCTAssertTrue(candidates[0].isExact)
        }
    }

    /// The dead rule from this repo's own policy file. It stays exact-only, and
    /// that is the right answer.
    func testTheRealDeadRuleStaysExactOnly() {
        let command = #"echo "=== hooks ===" && ls -la ~/.codex/hooks.json && cat ~/.codex/hooks.json"#
        XCTAssertEqual(RuleGeneralizer.candidates(for: bash(command)).count, 1)
    }

    // MARK: - File paths

    func testFilePathsWidenByDirectoryThenExtension() {
        XCTAssertEqual(texts(edit("/Users/g/proj/src/app.ts")),
                       ["Edit(/Users/g/proj/src/app.ts)",
                        "Edit(/Users/g/proj/src/*)",
                        "Edit(*.ts)"])
    }

    /// `*` crosses folders, so the summary says so.
    func testAFolderRuleSaysItCoversSubfolders() {
        XCTAssertEqual(RuleGeneralizer.candidates(for: edit("/Users/g/proj/src/app.ts"))[1].summary,
                       "Any file in src/ and its subfolders")
    }

    /// `Write(/Users/me/*)` is every file in the home folder.
    func testTheHomeFolderIsNeverOffered() {
        XCTAssertEqual(texts(edit("/Users/me/notes.md")), ["Edit(/Users/me/notes.md)", "Edit(*.md)"])
        XCTAssertEqual(texts(edit("/tmp/notes")), ["Edit(/tmp/notes)"])
    }

    /// `Write(/Users/me/.claude/*)` lets the agent rewrite its own settings.
    func testAHiddenFolderIsNeverOffered() {
        XCTAssertFalse(texts(edit("/Users/me/.claude/settings.json")).contains { $0.hasSuffix("/*)") })
        XCTAssertFalse(texts(edit("/Users/me/proj/.git/hooks/pre-commit")).contains { $0.hasSuffix("/*)") })
    }

    func testExtensionlessFileOffersOnlyItsDirectory() {
        XCTAssertEqual(texts(edit("/Users/g/proj/Makefile")),
                       ["Edit(/Users/g/proj/Makefile)", "Edit(/Users/g/proj/*)"])
    }

    /// Relative paths would produce nonsense globs.
    func testRelativePathsAreNotWidened() {
        XCTAssertEqual(texts(edit("src/app.ts")).count, 1)
    }

    // MARK: - Tool-only

    func testToolWithNoSubjectHasNothingToWiden() {
        let request = PermissionRequest(id: "1", toolName: "Read", summary: "Read", createdAt: epoch)
        XCTAssertEqual(texts(request), ["Read"])
        XCTAssertEqual(RuleGeneralizer.candidates(for: request)[0].summary, "Any use of Read")
    }

    /// The rule keeps the raw name — it is what the engine matches — and the
    /// promise under the Always button says it in words.
    func testAnMCPToolsRuleIsDescribedInWords() {
        let tool = "mcp__7adb9f71-433e-414a-a8a1-f17b52e5037f__trelloWriteCard"
        let request = PermissionRequest(id: "1", toolName: tool, summary: "x", createdAt: epoch)
        let exact = RuleGeneralizer.candidates(for: request)[0]
        XCTAssertEqual(exact.text, tool)
        XCTAssertEqual(exact.summary, "Any use of Trello: write card")
    }

    // MARK: - Recommendation

    /// A command family of two words is offered first.
    func testRecommendationIsATwoWordFamily() {
        XCTAssertEqual(RuleGeneralizer.recommended(for: bash("git log --oneline -5")).text,
                       "Bash(git log *)")
        XCTAssertEqual(RuleGeneralizer.recommended(for: bash("git push origin feature/checkout")).text,
                       "Bash(git push origin *)")
    }

    /// A bare program is a choice, never the default: `npm *` covers
    /// `npm publish`.
    func testABareProgramIsNeverTheDefault() {
        XCTAssertTrue(RuleGeneralizer.recommended(for: bash("npm install")).isExact)
        XCTAssertEqual(texts(bash("npm install")), ["Bash(npm install)", "Bash(npm *)"], "still offered")
    }

    /// A folder is offered first only inside the project, below its top
    /// folder, and with nothing hidden on the way.
    func testAFolderIsTheDefaultOnlyWellInsideTheProject() {
        let file = edit("/Users/g/proj/src/checkout/Cart.swift")
        XCTAssertEqual(RuleGeneralizer.recommended(for: file, projectRoot: "/Users/g/proj").text,
                       "Edit(/Users/g/proj/src/checkout/*)")
        XCTAssertTrue(RuleGeneralizer.recommended(for: file).isExact, "no project, no folder")
        XCTAssertTrue(RuleGeneralizer.recommended(for: file, projectRoot: "/Users/g/other").isExact)
        XCTAssertTrue(RuleGeneralizer.recommended(for: edit("/Users/g/proj/README.md"),
                                                  projectRoot: "/Users/g/proj").isExact,
                      "the project's top folder is the whole project")
        XCTAssertTrue(RuleGeneralizer.recommended(for: edit("/Users/g/proj/.github/workflows/ci.yml"),
                                                  projectRoot: "/Users/g/proj").isExact)
        XCTAssertTrue(RuleGeneralizer.recommended(for: edit("/Users/g/proj-old/src/a.swift"),
                                                  projectRoot: "/Users/g/proj").isExact)
    }

    // MARK: - What "Always" says

    private func sentence(_ request: PermissionRequest, at index: Int, inProject: Bool = true) -> String {
        RuleGeneralizer.sentence(for: RuleGeneralizer.candidates(for: request)[index],
                                 toolName: request.toolName, inProject: inProject)
    }

    func testTheSentenceSaysWhatIsAllowedAndWhere() {
        XCTAssertEqual(sentence(bash("git log --oneline -5"), at: 1),
                       "Always allow any `git log` command, in this project")
        XCTAssertEqual(sentence(bash("git log --oneline -5"), at: 0, inProject: false),
                       "Always allow this exact command, in every project")
        XCTAssertEqual(sentence(edit("/Users/g/proj/src/app.ts"), at: 0),
                       "Always allow editing this file, in this project")
        XCTAssertEqual(sentence(edit("/Users/g/proj/src/app.ts"), at: 1),
                       "Always allow editing any file in src/ and its subfolders, in this project")
        XCTAssertEqual(sentence(edit("/Users/g/proj/src/app.ts"), at: 2),
                       "Always allow editing any .ts file, in any folder, in this project")
        let write = PermissionRequest(id: "1", toolName: "Write", summary: "Edit", target: "/Users/g/proj/a/b.md",
                                      createdAt: epoch)
        XCTAssertEqual(sentence(write, at: 1), "Always allow writing any file in a/ and its subfolders, in this project")
    }

    /// The rule's text never reaches the sentence.
    func testTheSentenceHasNoRuleSyntax() {
        for request in [bash("git log --oneline -5"), bash("npm test"), edit("/Users/g/proj/src/app.ts")] {
            for (index, candidate) in RuleGeneralizer.candidates(for: request).enumerated() {
                let words = sentence(request, at: index)
                XCTAssertFalse(words.contains(candidate.text), words)
                XCTAssertFalse(words.contains("Bash(") || words.contains("Edit("), words)
            }
        }
    }

    /// A tool-wide rule says how wide: one file read allowed every read.
    func testAToolWideRuleSaysSo() {
        let read = PermissionRequest(id: "1", toolName: "Read", summary: "Read", createdAt: epoch)
        XCTAssertEqual(sentence(read, at: 0), "Always allow reading any file on this Mac, in this project")
        let tool = "mcp__7adb9f71-433e-414a-a8a1-f17b52e5037f__trelloWriteCard"
        let mcp = PermissionRequest(id: "1", toolName: tool, summary: "x", createdAt: epoch)
        XCTAssertEqual(sentence(mcp, at: 0, inProject: false),
                       "Always allow any use of Trello: write card, in every project")
    }

    /// But never invents breadth to feel useful.
    func testRecommendationFallsBackToExact() {
        XCTAssertTrue(RuleGeneralizer.recommended(for: bash("ls")).isExact)
        XCTAssertTrue(RuleGeneralizer.recommended(for: bash("echo a && ls")).isExact)
    }

    func testRecommendationAlwaysMatchesTheRequest() throws {
        for command in ["git log -5", "npm test", "ls", "echo a && b", "swift build -c release"] {
            let request = bash(command)
            let rule = try PolicyRule(parsing: RuleGeneralizer.recommended(for: request).text)
            XCTAssertTrue(rule.matches(request), command)
        }
    }

    /// Every candidate has to parse, or the file it lands in stops loading and
    /// takes every other rule down with it.
    func testEveryCandidateParses() {
        for command in ["git log --oneline -5", "npm run build", "ls -la", "echo a && b"] {
            for candidate in RuleGeneralizer.candidates(for: bash(command)) {
                XCTAssertNoThrow(try PolicyRule(parsing: candidate.text), candidate.text)
            }
        }
    }
}

/// Suggestions carry the same ladder, so Settings and the Always button cannot
/// disagree about what a rule for a given gate should be.
final class SuggestionGeneralizationTests: XCTestCase {
    private func log(_ command: String, times: Int) -> GateLog {
        var log = GateLog()
        let request = bash(command)
        for index in 0..<times {
            log.append(GateRecord(request: request, outcome: .allowedOnce,
                                  decidedAt: epoch.addingTimeInterval(TimeInterval(index))))
        }
        return log
    }

    func testSuggestionOffersTheLadder() throws {
        let suggestion = try XCTUnwrap(PolicySuggestions.from(log("git log --oneline -5", times: 2),
                                                              policy: Policy()).first)
        XCTAssertEqual(suggestion.candidates.map(\.text),
                       ["Bash(git log --oneline -5)", "Bash(git log *)", "Bash(git *)"])
    }

    /// The default is the same one the Always button starts on.
    func testRecommendedMatchesTheAlwaysButton() throws {
        let suggestion = try XCTUnwrap(PolicySuggestions.from(log("git log --oneline -5", times: 2),
                                                              policy: Policy()).first)
        XCTAssertEqual(suggestion.recommended.text,
                       RuleGeneralizer.recommended(for: bash("git log --oneline -5")).text)
    }

    /// Nothing safe to widen means no picker and no invented breadth. Note the
    /// command is deliberately harmless — `echo a && rm -rf b` trips the risk
    /// floor and is never offered for allow at all, which is the safety rule
    /// doing its job rather than a gap in the ladder.
    func testCompoundSuggestionOffersOnlyTheLiteral() throws {
        let suggestion = try XCTUnwrap(PolicySuggestions.from(log("echo a && ls b", times: 2),
                                                              policy: Policy()).first)
        XCTAssertEqual(suggestion.candidates.count, 1)
        XCTAssertTrue(suggestion.recommended.isExact)
    }

    /// And the floor still wins over the whole feature: a risky compound is not
    /// suggested, laddered or otherwise.
    func testRiskyCompoundIsNotSuggestedAtAll() {
        XCTAssertTrue(PolicySuggestions.from(log("echo a && rm -rf b", times: 2),
                                             policy: Policy()).isEmpty)
    }

    /// Every rung must still cover the gates it was derived from, or accepting a
    /// suggestion would write a rule that changes nothing.
    func testEveryRungCoversTheOriginalGate() throws {
        let request = bash("npm run build --verbose")
        let suggestion = try XCTUnwrap(PolicySuggestions.from(log("npm run build --verbose", times: 2),
                                                              policy: Policy()).first)
        for candidate in suggestion.candidates {
            XCTAssertTrue(try PolicyRule(parsing: candidate.text).matches(request), candidate.text)
        }
    }
}
