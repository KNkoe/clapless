import XCTest
@testable import ClaplessKit

final class EditSessionTests: XCTestCase {
    func testSessionSurvivesASaveAndAnOlderFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("edit-\(UUID().uuidString)/session.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        var session = EditSession()
        session.background = .studio
        session.notes = "Keep the joke"
        session.comments = [.init(video: "source", start: 3, end: 7.5, text: "Cut this", created: Date(timeIntervalSince1970: 9))]
        session.runs = [.init(id: 1, started: Date(timeIntervalSince1970: 0), state: .done, harness: "claude",
                              model: "claude-sonnet-5-5", style: "reel", video: "/v1.mp4")]
        try session.save(file)
        XCTAssertEqual(EditSession.load(file), session)
        XCTAssertEqual(EditSession.load(file).videos, ["/v1.mp4"])

        try Data(#"{"notes":"old"}"#.utf8).write(to: file)
        let old = EditSession.load(file)
        XCTAssertEqual(old.background, .automatic)
        try Data(#"{"background":"MacBook Studio","notes":"kept"}"#.utf8).write(to: file)
        XCTAssertEqual(EditSession.load(file).background, .studio)
        XCTAssertEqual(EditSession.load(file).notes, "kept")
        XCTAssertEqual(old.notes, "old")
        XCTAssertTrue(old.comments.isEmpty)
        XCTAssertFalse(old.queued)
    }

    func testClockWords() {
        XCTAssertEqual(EditClock.words(0), "0:00.0")
        XCTAssertEqual(EditClock.words(75.25), "1:15.2")
        XCTAssertEqual(EditSession.Comment(video: "source", start: 1, end: 2, text: "").span, "0:01.0–0:02.0")
    }

    func testCommandsForEachAgent() {
        let sonnet = AgentModel.claude[0]
        XCTAssertEqual(sonnet.id, "claude-sonnet-5-5")
        let claude = AgentCommand.arguments(.claude, model: sonnet, prompt: "go", folder: "/t")
        XCTAssertEqual(Array(claude.prefix(4)), ["-p", "go", "--model", "claude-sonnet-5-5"])
        XCTAssertTrue(claude.contains("stream-json"))

        let local = AgentCommand.arguments(.codex, model: .init(id: "qwen3", name: "qwen3", local: true), prompt: "go", folder: "/t")
        XCTAssertEqual(local.first, "exec")
        XCTAssertTrue(local.contains("--oss"))
        XCTAssertEqual(local.last, "go")
        XCTAssertFalse(AgentCommand.arguments(.codex, model: .init(id: "gpt", name: "gpt"), prompt: "go", folder: "/t").contains("--oss"))

        XCTAssertEqual(AgentCommand.arguments(.opencode, model: .init(id: "ollama/qwen3", name: "q"), prompt: "go", folder: "/t"),
                       ["run", "--format", "json", "--auto", "-m", "ollama/qwen3", "go"])
    }

    func testReadableOutput() {
        let claude = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Found the take.\nIt is 3 min."},{"type":"tool_use","name":"Bash","input":{"command":"ls","description":"List takes"}}]}}"#
        XCTAssertEqual(AgentOutput.readable(claude), ["Found the take. It is 3 min.", "→ List takes"])
        XCTAssertEqual(AgentOutput.readable(#"{"type":"result","is_error":true,"result":"limit"}"#), ["Error: limit"])
        XCTAssertEqual(AgentOutput.readable(#"{"type":"system","subtype":"init"}"#), [])

        let codex = #"{"type":"item.completed","item":{"type":"agent_message","text":"Cutting now"}}"#
        XCTAssertEqual(AgentOutput.readable(codex), ["Cutting now"])
        XCTAssertEqual(AgentOutput.readable(#"{"type":"item.started","item":{"type":"command_execution","command":"ffmpeg -i a"}}"#),
                       ["→ ffmpeg -i a"])

        XCTAssertEqual(AgentOutput.readable(#"{"type":"text","part":{"text":"Hello"}}"#), ["Hello"])
        XCTAssertEqual(AgentOutput.readable("plain words"), ["plain words"])
        XCTAssertEqual(AgentOutput.readable("   "), [])
    }

    func testPromptCarriesEverythingAndNeverAsks() {
        let prompt = EditPrompt(
            take: "/m/Clapless/t1",
            tracks: [.init(name: "Camera", detail: "3:10")],
            media: ["/m/Clapless/t1/edit/media/logo.png"],
            notes: "  Short please ",
            style: EditStyle(id: "reel", name: "Reel", skill: "reel", instructions: "Blue accent"),
            skillFile: "/s/reel/SKILL.md",
            comments: [.init(video: "/r/v1.mp4", start: 12, end: 14, text: "Too long"),
                       .init(video: "/m/Clapless/t1/camera.mov", start: 2, text: "False start")],
            revisionOf: "/r/v1.mp4", project: "/r", result: "/m/Clapless/t1/edit/runs/2/result.json")
        let text = prompt.text(slashCommand: true)
        XCTAssertTrue(text.hasPrefix("/reel\n"))
        XCTAssertFalse(prompt.text(slashCommand: false).hasPrefix("/"))
        for part in ["/s/reel/SKILL.md", "logo.png", "Short please", "Blue accent", "0:12.0–0:14.0 on v1.mp4: Too long",
                     "0:02.0 on the raw take's camera.mov: False start", "new version", "Never stop to ask", "runs/2/result.json"] {
            XCTAssertTrue(text.contains(part), part)
        }
        // Sorted by time.
        XCTAssertLessThan(text.range(of: "False start")!.lowerBound, text.range(of: "Too long")!.lowerBound)
    }

    func testStyleNamedAfterSkill() {
        XCTAssertEqual(EditStyle.named(after: "panel-reel").name, "Panel Reel")
        XCTAssertEqual(EditStyle.preferredSkills.first, "reel")
    }

    func testActivityFollowsTheAgent() {
        let heartbeat = #"{"type":"tool_progress","tool_name":"Bash","elapsed_time_seconds":300,"description":"Run the cut"}"#
        XCTAssertEqual(AgentOutput.activity(heartbeat), .doing("Run the cut", elapsed: 300))
        let use = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Ok"},{"type":"tool_use","name":"Read","input":{"file_path":"/a/SKILL.md"}}]}}"#
        XCTAssertEqual(AgentOutput.activity(use), .doing("Read SKILL.md", elapsed: nil))
        XCTAssertEqual(AgentOutput.activity(#"{"type":"user","message":{"content":[]}}"#), .thinking)
        XCTAssertEqual(AgentOutput.activity(#"{"type":"item.started","item":{"type":"command_execution","command":"ffmpeg"}}"#),
                       .doing("ffmpeg", elapsed: nil))
        XCTAssertNil(AgentOutput.activity(#"{"type":"system","subtype":"init"}"#))
        XCTAssertNil(AgentOutput.activity("plain words"))
        let wake = #"{"type":"user","message":{"content":[{"type":"tool_result","content":"Next wakeup scheduled for 20:42:00 (in 1248s)."}]}}"#
        XCTAssertEqual(AgentOutput.activity(wake), .waiting(until: "20:42"))
        XCTAssertEqual(AgentOutput.activity(#"{"type":"result","subtype":"success","result":"Waiting"}"#), .waiting(until: nil))
        // The progress list still marks tools with an arrow.
        XCTAssertEqual(AgentOutput.readable(use), ["Ok", "→ Read SKILL.md"])
    }

    func testNewPartsAreTheOnesNoFinishedVideoHas() {
        var session = EditSession()
        session.parts = ["b", "c"]
        XCTAssertEqual(session.newParts, ["b", "c"])
        session.runs = [.init(id: 1, started: Date(), state: .done, harness: "claude", model: "m", style: "Reel",
                              video: "/v1.mp4", notes: "tighter", parts: ["b"])]
        XCTAssertEqual(session.newParts, ["c"])
        session.runs.append(.init(id: 2, started: Date(), state: .failed, harness: "claude", model: "m", style: "Reel", parts: ["b", "c"]))
        XCTAssertEqual(session.newParts, ["c"])
    }

    func testPromptListsLaterRecordings() {
        let prompt = EditPrompt(
            take: "/t", tracks: [.init(name: "Camera", detail: "camera.mov")],
            parts: [.init(folder: "/u", tracks: [.init(name: "Camera", detail: "camera.mov, 0:40")], new: true)],
            media: [], notes: "", style: .named(after: "reel"), skillFile: nil,
            comments: [.init(video: "/u/camera.mov", start: 3, text: "cut the cough")],
            revisionOf: "/v1.mp4", project: "/p", result: "/r.json")
        let text = prompt.text(slashCommand: false)
        XCTAssertTrue(text.contains("- Recording 2, in /u (new: add it to the video):"))
        XCTAssertTrue(text.contains("  - Camera: camera.mov, 0:40"))
        XCTAssertTrue(text.contains("on recording 2's camera.mov: cut the cough"))
    }
}

final class EditResultTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testAResultCountsOnlyWhenItsVideoIsThere() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("result.json")
        let video = dir.appendingPathComponent("v1.mp4")
        XCTAssertNil(EditResult.read(file))
        try Data(#"{"video": "\#(video.path)", "summary": "Done"}"#.utf8).write(to: file)
        XCTAssertNil(EditResult.read(file), "named, but not made yet")
        try Data("x".utf8).write(to: video)
        XCTAssertEqual(EditResult.read(file)?.video, video.path)
        XCTAssertEqual(EditResult.read(file)?.summary, "Done")
        try Data(#"{"video": "\#(video.path)"#.utf8).write(to: file)
        XCTAssertNil(EditResult.read(file), "still being written")
        try Data(#"{"problem": "No sound"}"#.utf8).write(to: file)
        XCTAssertEqual(EditResult.read(file)?.problem, "No sound")
    }

    func testAnAgentIsStoppedOnceItsResultHasSettled() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("result.json")
        try Data(#"{"problem": "No sound"}"#.utf8).write(to: file)
        let result = try XCTUnwrap(EditResult.read(file))
        XCTAssertFalse(result.settled(at: result.changed.addingTimeInterval(2)), "let it say its last words")
        XCTAssertTrue(result.settled(at: result.changed.addingTimeInterval(EditResult.grace + 1)))
    }

    func testADeliveredVideoIsDoneEvenIfStopWasPressed() {
        XCTAssertEqual(EditSession.Run.State.ended(video: "/v1.mp4", stopped: true), .done)
        XCTAssertEqual(EditSession.Run.State.ended(video: nil, stopped: true), .stopped)
        XCTAssertEqual(EditSession.Run.State.ended(video: nil, stopped: false), .failed)
    }

    func testBackgroundHandoff() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("room \(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var prompt = EditPrompt(take: "/t", tracks: [], media: [], notes: "", style: .named(after: "reel"),
                                skillFile: nil, comments: [], revisionOf: "/v1", project: nil,
                                result: dir.appendingPathComponent("result.json").path)
        XCTAssertFalse(prompt.text(slashCommand: false).contains("--room"))
        prompt.background = .camera
        XCTAssertTrue(prompt.text(slashCommand: true).contains("original camera background"))
        prompt.background = .studio
        XCTAssertThrowsError(try prompt.prepareBackground(script: nil))
        let resources = dir.appendingPathComponent("resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let script = resources.appendingPathComponent("source.py")
        try Data("test".utf8).write(to: script)
        XCTAssertThrowsError(try prompt.prepareBackground(script: script))
        let plate = Data("plate".utf8)
        try plate.write(to: resources.appendingPathComponent("StudioPlate.png"))
        XCTAssertThrowsError(try prompt.prepareBackground(script: script))
        try Data("motion".utf8).write(to: resources.appendingPathComponent("StudioMotion.py"))
        try Data("clip".utf8).write(to: resources.appendingPathComponent("StudioEarth.mp4"))
        try prompt.prepareBackground(script: script)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("StudioPlate.png")), plate)
        let room = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: prompt.roomFile)) as? [String: Any])
        let set = try XCTUnwrap(room["set"] as? String)
        let instruction = prompt.text(slashCommand: false)
        XCTAssertTrue(instruction.contains("open floor"))
        XCTAssertTrue(instruction.contains("one fixed crop"))
        XCTAssertFalse(instruction.contains("chair"))
        let motion = try XCTUnwrap(room["animate"] as? String)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: motion)), Data("motion".utf8))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("StudioEarth.mp4")), Data("clip".utf8))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: set)), Data("test".utf8))
        XCTAssertTrue(prompt.text(slashCommand: false).contains("--room \"\(prompt.roomFile.path)\""))
    }

    func testThePromptTellsTheAgentToEndAfterDelivering() {
        let prompt = EditPrompt(take: "/t", tracks: [], media: [], notes: "", style: .named(after: "reel"),
                                skillFile: nil, comments: [], revisionOf: nil, project: nil, result: "/r.json")
        XCTAssertTrue(prompt.text(slashCommand: false).contains("Then end your turn"))
    }
}
