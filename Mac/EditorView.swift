import SwiftUI
import UniformTypeIdentifiers

/// The editor for one take: what it holds on the left, the picture in the middle, the style, agent,
/// notes and comments on the right, and the frames along the bottom. Playing hides everything else.
struct EditorView: View {
    static let size = CGSize(width: 1320, height: 860)

    @ObservedObject var editor: EditorModel
    @ObservedObject private var catalog = AgentCatalog.shared
    @ObservedObject private var styles = StyleStore.shared
    @StateObject private var player = PlayerModel()
    @State private var focus = false
    @State private var selection: ClosedRange<Double>?
    @State private var point: Double?
    @State private var draft = ""
    @State private var addingStyle = false
    @State private var dropping = false

    init(take: String, mac: MacModel) {
        editor = EditorModel.model(for: take, mac: mac)
    }

    var body: some View {
        ZStack {
            Brand.ink.ignoresSafeArea()
            if focus {
                watching.transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    header.frame(height: 38)
                    Rule()
                    HStack(spacing: 0) {
                        project.frame(width: 270)
                        Rule(vertical: true)
                        stage.frame(maxWidth: .infinity)
                        Rule(vertical: true)
                        controls.frame(width: 330)
                    }
                    Rule()
                    timeline.frame(height: 150)
                }
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.2), value: focus)
        .onAppear { player.load(editor.shown) }
        .onChange(of: editor.shown) { _, path in
            selection = nil
            point = nil
            player.load(path)
        }
        .onChange(of: player.playing) { _, playing in if !playing { focus = false } }
        .sheet(isPresented: $addingStyle) { StyleSheet(skills: catalog.skills) { style in editor.session.styleID = style.id } }
        .navigationTitle("Editor · \(editor.take)")
    }

    // MARK: - Watching: only the picture

    private var watching: some View {
        ZStack(alignment: .bottom) {
            PlayerSurface(player: player.player)
                .contentShape(Rectangle())
                .onTapGesture { player.pause() }
            VStack(spacing: 8) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Brand.bone.opacity(0.15))
                        Rectangle().fill(Brand.red)
                            .frame(width: player.duration > 0 ? geometry.size.width * player.time / player.duration : 0)
                    }
                }
                .frame(height: 2)
                Text("\(EditClock.words(player.time)) / \(EditClock.words(player.duration)) · click or Esc to stop")
                    .font(Brand.digits(10, 500)).foregroundStyle(Brand.grey)
            }
            .padding(.horizontal, 24).padding(.bottom, 14).padding(.top, 40)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
            Button("") { player.pause() }.keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0)
            Button("") { player.pause() }.keyboardShortcut(.space, modifiers: []).opacity(0).frame(width: 0, height: 0)
        }
        .background(Color.black)
        .ignoresSafeArea()
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Wordmark(size: 15)
            Caption(text: "Editor", colour: Brand.bone)
            Text(editor.record.map { $0.created.formatted(.dateTime.day().month(.abbreviated).hour().minute()) } ?? editor.take)
                .font(Brand.digits(12, 600)).foregroundStyle(Brand.grey)
            Spacer()
            if let run = editor.session.running {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Caption(text: "Editing · \(timecode(context.date.timeIntervalSince(run.started)))", colour: Brand.bone)
                    }
                }
            } else if let run = editor.session.runs.last {
                Caption(text: run.state == .done ? "Video ready" : run.state == .failed ? "Edit failed" : "Edit stopped",
                        colour: run.state == .done ? Brand.green : run.state == .failed ? Brand.red : Brand.grey)
            }
        }
        .padding(.leading, 84)
        .padding(.trailing, 16)
    }

    // MARK: - Left: what the project holds

    private var project: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                section("In this take")
                if editor.tracks.isEmpty {
                    note("Nothing has arrived yet.")
                }
                ForEach(editor.tracks, id: \.name) { track in
                    trackRow(icon: icon(track.name), name: track.name, detail: track.detail.components(separatedBy: ", ").dropFirst().joined(separator: " · "))
                }
                if let waiting = cameraWaiting {
                    trackRow(icon: "iphone", name: "Camera", detail: waiting, tint: Brand.amber)
                }
                if let sync = syncWords {
                    trackRow(icon: "waveform.path.ecg", name: "Sync", detail: sync.text, tint: sync.tint)
                }
                Rule().padding(.top, 8)
                HStack {
                    Caption(text: "Added media")
                    Spacer()
                    smallButton("Add…") { editor.chooseMedia() }
                        .help("Pictures, clips or sound for this video")
                }
                .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
                ForEach(editor.session.media, id: \.self) { name in
                    HStack(spacing: 8) {
                        Image(systemName: mediaIcon(name)).font(.system(size: 11)).foregroundStyle(Brand.grey).frame(width: 16)
                        Text(name).font(Brand.font(12, 500)).foregroundStyle(Brand.bone).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button { editor.removeMedia(name) } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Brand.grey)
                                .frame(width: 20, height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .help("Remove from this video")
                        .accessibilityLabel("Remove \(name)")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 5)
                }
                dropZone.padding(14)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            accept(providers)
            return true
        }
    }

    private var dropZone: some View {
        Text("Drop pictures, clips or sound here")
            .font(Brand.font(11.5, 500))
            .foregroundStyle(dropping ? Brand.bone : Brand.grey)
            .frame(maxWidth: .infinity, minHeight: 64)
            .overlay(Rectangle().strokeBorder(dropping ? Brand.bone : Brand.rule, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
    }

    private func accept(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                DispatchQueue.main.async { editor.addMedia([url]) }
            }
        }
    }

    private var cameraWaiting: String? {
        guard let record = editor.record, record.camera == nil, record.status != .failed else { return nil }
        if record.status == .recording { return "recording" }
        guard let progress = editor.progress, progress.listed > 0 else { return "waiting for the iPhone" }
        return "on its way · \(Int(Double(progress.received) / Double(progress.listed) * 100))%"
    }

    private var syncWords: (text: String, tint: Color)? {
        guard let record = editor.record, record.mic != nil, record.camera != nil else { return nil }
        guard let sync = record.sync, sync.tried == true else { return ("lining up by sound…", Brand.grey) }
        if !sync.matchedBySound { return ("sound did not match", Brand.red) }
        return (sync.weak == true ? "weak, check lip sync" : "matched by sound", sync.weak == true ? Brand.amber : Brand.green)
    }

    private func icon(_ track: String) -> String {
        switch track {
        case "Camera": "iphone"
        case "Screen": "display"
        default: "mic"
        }
    }

    private func mediaIcon(_ name: String) -> String {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return "doc" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .audio) { return "waveform" }
        return "doc"
    }

    private func trackRow(icon: String, name: String, detail: String, tint: Color = Brand.bone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(tint).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(Brand.font(13, 600)).foregroundStyle(Brand.bone)
                Text(detail).font(Brand.digits(11, 500)).foregroundStyle(tint == Brand.bone ? Brand.grey : tint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Middle: the picture

    private var stage: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(editor.sourceVideos) { video in tab(video) }
                if !editor.finishedVideos.isEmpty {
                    Rule(vertical: true).frame(height: 16).padding(.horizontal, 4)
                    ForEach(editor.finishedVideos) { video in tab(video) }
                }
                Spacer()
                if let shown = editor.shown {
                    smallButton("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: shown)])
                    }
                }
            }
            .padding(.horizontal, 14).frame(height: 40)
            Rule()
            ZStack {
                if editor.shown != nil {
                    PlayerSurface(player: player.player)
                        .aspectRatio(player.size, contentMode: .fit)
                        .overlay(CornerMarks(length: 12).stroke(Brand.bone.opacity(0.5), lineWidth: 1).padding(-6))
                        .padding(24)
                } else {
                    VStack(spacing: 8) {
                        DraftingGrid(step: 24)
                    }
                    .overlay(Text(cameraWaiting.map { "Camera \($0)" } ?? "No picture yet")
                        .font(Brand.font(13, 500)).foregroundStyle(Brand.grey))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rule()
            HStack(spacing: 14) {
                Button {
                    focus = true
                    player.play()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill").font(.system(size: 12))
                        Caption(text: "Play", colour: Brand.ink)
                    }
                    .foregroundStyle(Brand.ink)
                    .padding(.horizontal, 14).frame(height: 30)
                    .background(Brand.bone)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(player.duration == 0)
                .opacity(player.duration == 0 ? 0.35 : 1)
                .help("Play, with nothing else on screen (⌘P). Click, Space or Esc to stop.")
                Text("\(EditClock.words(player.time)) / \(EditClock.words(player.duration))")
                    .font(Brand.digits(12, 600)).foregroundStyle(Brand.bone)
                Spacer()
                if let shown = editor.shown, let run = editor.session.runs.first(where: { $0.video == shown }), let summary = run.summary {
                    Text(summary).font(Brand.font(11, 500)).foregroundStyle(Brand.grey).lineLimit(2)
                        .help(summary)
                }
            }
            .padding(.horizontal, 14).frame(height: 50)
        }
    }

    private func tab(_ video: EditorModel.Video) -> some View {
        let on = editor.shown == video.path
        return Button { editor.shown = video.path } label: {
            Caption(text: video.name, colour: on ? Brand.ink : Brand.bone)
                .padding(.horizontal, 10).frame(height: 24)
                .background(on ? Brand.bone : Color.clear)
                .overlay(Rectangle().strokeBorder(on ? Brand.bone : Brand.rule, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(video.path)
    }

    // MARK: - Right: how to edit it

    private var controls: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section("Style")
                    styleMenu.padding(.horizontal, 14)
                    section("Agent")
                    HStack(spacing: 6) {
                        harnessMenu
                        modelMenu
                    }
                    .padding(.horizontal, 14)
                    if let missing = agentProblem {
                        Text(missing).font(Brand.font(11, 500)).foregroundStyle(Brand.amber)
                            .padding(.horizontal, 14).padding(.top, 6)
                    }
                    section("Notes for the agent")
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $editor.session.notes)
                            .font(Brand.font(12.5, 500))
                            .scrollContentBackground(.hidden)
                            .foregroundStyle(Brand.bone)
                            .padding(6)
                        if editor.session.notes.isEmpty {
                            Text("Optional. Anything it should know: what to cut, what to show, who it is for.")
                                .font(Brand.font(12, 500)).foregroundStyle(Brand.grey.opacity(0.7))
                                .padding(.horizontal, 11).padding(.vertical, 6)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(height: 96)
                    .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
                    .padding(.horizontal, 14)
                    commentList
                    runReport
                }
                .padding(.bottom, 14)
            }
            Rule()
            editButton.padding(14)
        }
    }

    private var styleMenu: some View {
        let current = styles.style(editor.session.styleID)
        return Menu {
            ForEach(styles.styles) { style in
                Button {
                    editor.session.styleID = style.id
                } label: {
                    Text(style.id == styles.defaultID ? "\(style.name) (default)" : style.name)
                }
            }
            Divider()
            Button("Add a style…") { addingStyle = true }
            if current.id != styles.defaultID {
                Button("Make \(current.name) the default") { styles.makeDefault(current) }
                Button("Remove \(current.name)") {
                    styles.remove(current)
                    editor.session.styleID = styles.defaultID
                }
            }
        } label: {
            box(current.name, detail: current.id == styles.defaultID ? "default" : current.skill)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(AgentCatalog.skillFile(current.skill).map { "Uses the \(current.skill) skill: \($0.path)" }
              ?? "The \(current.skill) skill was not found")
    }

    private var harnessMenu: some View {
        Menu {
            ForEach(AgentHarness.allCases) { harness in
                Button(catalog.found[harness] == nil ? "\(harness.name) (not installed)" : harness.name) {
                    editor.choose(harness: harness, model: nil)
                }
                .disabled(catalog.found[harness] == nil)
            }
            Divider()
            Button("Look again") { catalog.refresh() }
        } label: {
            box(editor.harness.name, detail: nil)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(width: 128)
    }

    private var modelMenu: some View {
        let models = catalog.models(for: editor.harness)
        let cloud = models.filter { !$0.local }
        let local = models.filter(\.local)
        return Menu {
            if editor.harness == .opencode {
                // OpenCode lists many providers: one submenu each.
                ForEach(Dictionary(grouping: cloud, by: { String($0.id.split(separator: "/").first ?? "") })
                    .sorted(by: { $0.key < $1.key }), id: \.key) { provider, list in
                    Menu(provider) { ForEach(list) { model in modelButton(model) } }
                }
            } else {
                ForEach(cloud) { model in modelButton(model) }
            }
            if editor.harness != .claude {
                Section("On this Mac") {
                    if local.isEmpty {
                        Text(catalog.localModels.isEmpty ? "No local models (none in Ollama)" : "None set up for \(editor.harness.name)")
                    }
                    ForEach(local) { model in modelButton(model) }
                }
            }
        } label: {
            box(editor.model?.name ?? "Choose a model", detail: editor.model?.local == true ? "local" : nil)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    private func modelButton(_ model: AgentModel) -> some View {
        Button(model.id == editor.session.model ? "✓ \(model.name)" : model.name) {
            editor.choose(harness: editor.harness, model: model)
        }
    }

    private var agentProblem: String? {
        guard catalog.looked else { return nil }
        if catalog.found[editor.harness] == nil { return "\(editor.harness.name) was not found on your PATH." }
        let style = styles.style(editor.session.styleID)
        if AgentCatalog.skillFile(style.skill) == nil { return "The \(style.skill) skill was not found." }
        return nil
    }

    private var commentList: some View {
        VStack(alignment: .leading, spacing: 0) {
            section(editor.session.comments.isEmpty ? "Comments" : "Comments · \(editor.session.comments.count)")
            if editor.session.comments.isEmpty {
                Text("Click a moment on the timeline, or drag across a stretch, then write what should change.")
                    .font(Brand.font(11.5, 500)).foregroundStyle(Brand.grey)
                    .padding(.horizontal, 14)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(editor.session.comments.sorted { ($0.video, $0.start) < ($1.video, $1.start) }) { comment in
                commentRow(comment)
            }
        }
    }

    private func commentRow(_ comment: EditSession.Comment) -> some View {
        let here = comment.video == editor.shown
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Rectangle().fill(Brand.amber.opacity(comment.sentIn == nil ? 1 : 0.4)).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(comment.span + " · " + videoName(comment.video) + (comment.sentIn.map { " · sent in edit \($0)" } ?? ""))
                    .font(Brand.digits(10.5, 600)).foregroundStyle(Brand.grey)
                Text(comment.text).font(Brand.font(12.5, 500))
                    .foregroundStyle(comment.sentIn == nil ? Brand.bone : Brand.grey)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if comment.sentIn == nil {
                Button { editor.removeComment(comment.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Brand.grey)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Delete comment")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            editor.shown = comment.video
            DispatchQueue.main.asyncAfter(deadline: .now() + (here ? 0 : 0.4)) {
                player.seek(comment.start)
                if let end = comment.end { selection = comment.start...end; point = nil } else { point = comment.start; selection = nil }
            }
        }
    }

    private func videoName(_ path: String) -> String {
        (editor.sourceVideos + editor.finishedVideos).first { $0.path == path }?.name ?? (path as NSString).lastPathComponent
    }

    @ViewBuilder private var runReport: some View {
        if let run = editor.session.running ?? editor.session.runs.last {
            VStack(alignment: .leading, spacing: 6) {
                section("Edit \(run.id) · \(AgentHarness(rawValue: run.harness)?.name ?? run.harness) · \(run.model)")
                if run.state != .running, let text = run.state == .done ? run.summary : run.problem {
                    Text(text).font(Brand.font(12, 500))
                        .foregroundStyle(run.state == .failed ? Brand.red : Brand.bone)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .textSelection(.enabled)
                }
                ForEach(Array(editor.lines.suffix(run.state == .running ? 8 : 3).enumerated()), id: \.offset) { _, line in
                    Text(line).font(Brand.font(11, 500))
                        .foregroundStyle(line.hasPrefix("→") ? Brand.grey : Brand.bone.opacity(0.85))
                        .lineLimit(line.hasPrefix("→") ? 1 : 3)
                        .truncationMode(.tail)
                        .padding(.horizontal, 14)
                }
                if run.state != .running, run.project != nil || run.video != nil {
                    HStack(spacing: 6) {
                        if let project = run.project {
                            smallButton("Project folder") { NSWorkspace.shared.open(URL(fileURLWithPath: project)) }
                        }
                        smallButton("Full log") {
                            NSWorkspace.shared.open(editor.editFolder.appendingPathComponent("runs/\(run.id)/log.jsonl"))
                        }
                    }
                    .padding(.horizontal, 14).padding(.top, 4)
                }
            }
        }
    }

    private var editButton: some View {
        let running = editor.session.running != nil
        let readiness = editor.readiness
        let queued = editor.session.queued
        let comments = editor.session.open.count
        let title: String
        if running { title = "Stop editing" }
        else if queued { title = "Cancel: edit when ready" }
        else if case .waiting = readiness { title = "Edit when ready" }
        else if editor.revising != nil { title = comments > 0 ? "Revise · \(comments) comment\(comments == 1 ? "" : "s")" : "Edit again" }
        else { title = "Edit" }
        let blocked: String? = if case .blocked(let why) = readiness, !running { why } else { nil }
        let hint: String = {
            if let problem = editor.problem { return problem }
            if let blocked { return blocked }
            if running { return "It carries on if you close this window. You will be told when it is ready." }
            if case .waiting(let why) = readiness { return "\(why). It starts by itself once the take is ready." }
            if let revising = editor.revising {
                let name = editor.finishedVideos.first { $0.path == revising }?.name ?? "the last video"
                return editor.session.open.isEmpty && editor.session.notes.isEmpty
                    ? "Edits \(name) again as a new version. Add comments or notes to say what to change."
                    : "Changes \(name) as your comments and notes ask, as a new version."
            }
            let minutes = Int(((editor.length ?? 60) / 60 * 14 + 10).rounded())
            let about = minutes < 90 ? "\(minutes) min" : "\((Double(minutes) / 60).formatted(.number.precision(.fractionLength(0...1)))) h"
            return "Edits the whole video with \(styles.style(editor.session.styleID).name). Often about \(about) for this length."
        }()
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if running { editor.stop() }
                else if queued { editor.session.queued = false }
                else { editor.edit() }
            } label: {
                HStack {
                    Image(systemName: running || queued ? "stop.fill" : "wand.and.stars").font(.system(size: 13, weight: .semibold))
                    Text(title).font(Brand.font(14, 700))
                    Spacer()
                    if !running && !queued { Text("⌘E").font(Brand.digits(11, 600)).opacity(0.6) }
                }
                .foregroundStyle(running || queued ? Brand.bone : Brand.ink)
                .padding(.horizontal, 14).frame(height: 42)
                .background(running || queued ? Color.clear : Brand.red)
                .overlay(Rectangle().strokeBorder(running || queued ? Brand.rule : Brand.red, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .keyboardShortcut("e", modifiers: .command)
            .disabled(blocked != nil)
            .opacity(blocked != nil ? 0.35 : 1)
            Text(hint).font(Brand.font(11, 500))
                .foregroundStyle(editor.problem != nil || blocked != nil ? Brand.amber : Brand.grey)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Bottom: frames and commenting

    private var timeline: some View {
        VStack(spacing: 0) {
            EditorTimeline(player: player, comments: editor.session.comments.filter { $0.video == editor.shown },
                           selection: $selection, point: $point)
                .padding(.horizontal, 14).padding(.top, 8)
                .frame(height: 100)
                .disabled(editor.shown == nil)
            HStack(spacing: 10) {
                Caption(text: commentTarget.map { "Comment on \($0)" } ?? "Click or drag the frames",
                        colour: commentTarget == nil ? Brand.grey : Brand.bone)
                    .frame(width: 250, alignment: .leading)
                TextField("", text: $draft, prompt: Text("What should change here?").foregroundColor(Brand.grey.opacity(0.7)))
                    .textFieldStyle(.plain)
                    .font(Brand.font(13, 500))
                    .foregroundStyle(Brand.bone)
                    .padding(.horizontal, 10).frame(height: 30)
                    .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
                    .disabled(commentTarget == nil)
                    .onSubmit(addComment)
                smallButton("Add comment", action: addComment)
                    .disabled(commentTarget == nil || draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity)
        }
    }

    private var commentTarget: String? {
        if let selection { return "\(EditClock.words(selection.lowerBound))–\(EditClock.words(selection.upperBound))" }
        if let point { return EditClock.words(point) }
        return nil
    }

    private func addComment() {
        if let selection { editor.comment(draft, start: selection.lowerBound, end: selection.upperBound) }
        else if let point { editor.comment(draft, start: point, end: nil) }
        else { return }
        draft = ""
    }

    // MARK: - Pieces

    private func section(_ title: String) -> some View {
        Caption(text: title).padding(.horizontal, 14).padding(.top, 16).padding(.bottom, 8)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Brand.font(12, 500)).foregroundStyle(Brand.grey).padding(.horizontal, 14)
    }

    private func box(_ title: String, detail: String?) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Brand.font(12.5, 600)).foregroundStyle(Brand.bone).lineLimit(1)
            if let detail { Text(detail).font(Brand.font(11, 500)).foregroundStyle(Brand.grey).lineLimit(1) }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Brand.grey)
        }
        .padding(.horizontal, 10).frame(height: 30)
        .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Caption(text: title, colour: Brand.bone)
                .padding(.horizontal, 10).frame(height: 24)
                .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

/// Adds a style: a name, the skill that edits in it, and anything to add to that skill.
private struct StyleSheet: View {
    let skills: [String]
    let chosen: (EditStyle) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var skill = ""
    @State private var instructions = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a style").font(Brand.font(16, 700)).foregroundStyle(Brand.bone)
            Text("A style is a skill that edits whole videos, with anything you want added to it.")
                .font(Brand.font(12, 500)).foregroundStyle(Brand.grey)
            Caption(text: "Name")
            TextField("", text: $name, prompt: Text("Clean talking head"))
                .textFieldStyle(.roundedBorder)
            Caption(text: "Skill")
            Picker("", selection: $skill) {
                Text("Choose…").tag("")
                ForEach(skills, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            Caption(text: "Add to the skill (optional)")
            TextEditor(text: $instructions)
                .font(Brand.font(12.5, 500))
                .frame(height: 90)
                .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    let style = StyleStore.shared.add(name: name.trimmingCharacters(in: .whitespaces), skill: skill,
                                                      instructions: instructions)
                    chosen(style)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || skill.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Brand.ink)
        .preferredColorScheme(.dark)
        .onAppear { skill = skills.first { EditStyle.preferredSkills.contains($0) } ?? "" }
    }
}
