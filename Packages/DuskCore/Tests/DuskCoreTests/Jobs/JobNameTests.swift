// Job names and results as the original checks and words them (protocol/src/thread/run/job.rs).
import Foundation
import Testing
@testable import DuskCore

@Test func aNameIsOneShortLineWithItsSpacesTidied() throws {
    #expect(try JobName.check("  Run   the  test suite ") == "Run the test suite")
    #expect(throws: ToolFailure("name is empty: say in 2-6 words what the job does")) { try JobName.check(" \n ") }
    #expect(throws: ToolFailure("name must be one line without quotes")) { try JobName.check("Run \"tests\"") }
    #expect(throws: ToolFailure("name must be one line without quotes")) { try JobName.check("Run\ntests") }
    let tooLong = ToolFailure("name is too long: at most 8 words and 60 characters")
    #expect(throws: tooLong) { try JobName.check("one two three four five six seven eight nine") }
    #expect(throws: tooLong) { try JobName.check(String(repeating: "a", count: 61)) }
    #expect(try JobName.check(String(repeating: "я", count: 60)).count == 60)
}

@Test func aJobWithoutANameIsNamedFromItsCommand() {
    #expect(JobName.from(command: "\n  make  \"all\"  test\nsecond") == "make all test")
    #expect(JobName.from(command: "a b c d e f g h i j") == "a b c d e f g h")
    let long = JobName.from(command: String(repeating: "x", count: 80))
    #expect(long.count == 60 && long.hasSuffix("..."))
    #expect(JobName.from(command: " \n ") == "Background command")
}

@Test func aStreamKeepsItsHeadAndTailAndCountsTheCut() {
    var stream = JobStream()
    stream.push(Data("hello".utf8))
    #expect(stream.text == "hello")
    stream = JobStream()
    stream.push(Data(repeating: UInt8(ascii: "a"), count: JobStream.head))
    stream.push(Data(repeating: UInt8(ascii: "b"), count: JobStream.tail + 10))
    stream.push(Data("end".utf8))
    #expect(stream.text.hasPrefix(String(repeating: "a", count: JobStream.head) + "\n[13 bytes cut]\nbbb"))
    #expect(stream.text.hasSuffix("bend"))
    #expect(stream.text.utf8.count == JobStream.head + JobStream.tail + "\n[13 bytes cut]\n".utf8.count)
}

@Test func aResultReadsItsStatusFromHowTheCommandEnded() {
    #expect(JobReport.result(.exited(0), stdout: "done\n", stderr: "") == (.completed, "exit code: 0\nstdout:\ndone\n"))
    #expect(JobReport.result(.exited(2), stdout: "", stderr: "boom") == (.failed, "exit code: 2\nstderr:\nboom"))
    #expect(JobReport.result(.cancelled, stdout: "", stderr: "") == (.cancelled, "exit code: none (stopped)"))
    #expect(JobReport.result(.timedOut, stdout: "x", stderr: "").0 == .timedOut)
    #expect(JobReport.result(.failed("no shell"), stdout: "", stderr: "") == (.failed, "exit code: none (stopped)\nno shell"))
}

@Test func theTranscriptReadsAJobMessageBack() {
    let text = JobReport.message(job: "abc", name: "Run tests", status: .timedOut, output: "exit code: none (stopped)")
    #expect(text == "[background job abc \"Run tests\" finished: timed_out]\nexit code: none (stopped)")
    let result = JobResult(text)
    #expect(result.name == "Run tests" && result.status == "timed_out" && result.failed)
    #expect(result.output == "exit code: none (stopped)")
    #expect(!JobResult(JobReport.message(job: "a", name: "B c", status: .completed, output: "")).failed)
    let plain = JobResult("just text")
    #expect(plain.name.isEmpty && plain.output == "just text" && !plain.failed)
}
