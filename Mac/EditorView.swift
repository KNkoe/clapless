import SwiftUI
import UniformTypeIdentifiers

/// The editor for one take: the picture, the frames under it, and one side panel. The panel shows
/// only what editing needs; the take's files and past edits wait behind its tabs, and the style,
/// agent and model behind one menu. Playing hides everything else.
struct EditorView: View {
    static let size = CGSize(width: 1320, height: 860)

    @ObservedObject var editor: EditorModel
    @ObservedObject var mac: MacModel
    @ObservedObject private var catalog = AgentCatalog.shared
    @ObservedObject private var styles = StyleStore.shared
    @StateObject private var player = PlayerModel()
    @State private var focus = false
    @State private var selection: ClosedRange<Double>?
    @State private var point: Double?
    @State private var draft = ""
    @State private var addingStyle = false
    @State private var dropping = false
    @State private var library = false
    @State private var askingDelete = false
    @State private var tab = Tab.edit
    @State private var details = false

    enum Tab: String, CaseIterable { case edit = "Edit", take = "Take", history = "History" }

    init(take: String, mac: MacModel) {
        editor = EditorModel.model(for: take, mac: mac)
        self.mac = mac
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
                        stage.frame(maxWidth: .infinity)
                        Rule(vertical: true)
                        side.frame(width: 320)
                    }
                    Rule()
                    timeline.frame(height: 128)
                }
                .overlay(alignment: .topLeading) {
                    if library {
                        HStack(spacing: 0) {
                            TakesView(model: mac).frame(width: 360)
                            Rule(vertical: true)
                        }
                        .padding(.top, 39)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.2), value: focus)
        .animation(.easeOut(duration: 0.18), value: library)
        .onAppear { player.load(editor.shown) }
        .onChange(of: editor.shown) { _, path in
            selection = nil
            point = nil
            player.load(path)
        }
        .onChange(of: player.playing) { _, playing in if !playing { focus = false } }
        .sheet(isPresented: $addingStyle) {
            StyleSheet(skills: catalog.skills) { style in editor.session.styleID = style.id }.equatable()
        }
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
        ZStack {
            HStack(spacing: 12) {
                Wordmark(size: 15)
                Button { library.toggle() } label: {
                    Image(systemName: "rectangle.stack").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(library ? Brand.ink : Brand.bone)
                    .frame(width: 28, height: 24)
                    .background(library ? Brand.bone : Color.clear)
                    .overlay(Rectangle().strokeBorder(library ? Brand.bone : Brand.rule, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .keyboardShortcut("l", modifiers: .command)
                .help("Every take: open another, or delete one (⌘L)")
                .accessibilityLabel("Library")
                .accessibilityAddTraits(library ? .isSelected : [])
                Text(editor.record.map { $0.created.formatted(.dateTime.day().month(.abbreviated).hour().minute()) } ?? editor.take)
                    .font(Brand.digits(12, 600)).foregroundStyle(Brand.grey)
                Spacer()
                if let run = editor.session.running {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        HStack(spacing: 8) {
                            if editor.paused {
                                Image(systemName: "pause.fill").font(.system(size: 10)).foregroundStyle(Brand.amber)
                                Caption(text: "Agent paused", colour: Brand.amber)
                            } else {
                                Spinner(size: 13)
                                Caption(text: "Editing · \(timecode(context.date.timeIntervalSince(run.started)))", colour: Brand.bone)
                            }
                        }
                    }
                } else if let run = editor.session.runs.last {
                    Caption(text: run.state == .done ? "Video ready" : run.state == .failed ? "Edit failed" : "Edit stopped",
                            colour: run.state == .done ? Brand.green : run.state == .failed ? Brand.red : Brand.grey)
                }
            }
            ModeSwitch(model: mac)
        }
        .padding(.leading, 84)
        .padding(.trailing, 16)
    }

    // MARK: - Left: what the project holds

    private var project: some View {
        Group {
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
                ForEach(Array(editor.parts.enumerated()), id: \.element.take) { index, part in
                    partRow(index: index, part: part)
                }
                HStack(spacing: 6) {
                    smallButton("Record more…") { mac.showRecorder(extendingEditor: true) }
                        .disabled(mac.phase != .idle)
                        .help("Record another take that carries on this video")
                    if let record = editor.record {
                        smallButton("Delete take…") { askingDelete.toggle() }
                            .disabled(!mac.canDelete(record))
                            .opacity(mac.canDelete(record) ? 1 : 0.35)
                            .help(editor.session.running != nil ? "Deletes the take and stops its edit, then back to recording"
                                  : "A bad take? Delete it and go back to recording")
                    }
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.top, 8)
                if askingDelete, let record = editor.record {
                    DeleteQuestion(takes: [record], size: mac.size(of: record), linked: mac.linked,
                                   delete: { toTrash in
                                       askingDelete = false
                                       mac.delete([record], toTrash: toTrash)
                                   },
                                   cancel: { askingDelete = false })
                        .padding(.top, 10)
                }
                Rule().padding(.top, 12)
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
    }

    private func partRow(index: Int, part: TakeRecord) -> some View {
        let isNew = editor.session.newParts.contains(part.take) && editor.revising != nil
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Caption(text: "Recording \(index + 2)" + (isNew ? " · new" : ""), colour: isNew ? Brand.amber : Brand.grey)
                Spacer()
                if editor.session.running == nil {
                    Button { editor.removePart(part.take) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Brand.grey)
                            .frame(width: 20, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .help("Leave this recording out of the video. The take itself stays.")
                    .accessibilityLabel("Remove recording \(index + 2)")
                }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 2)
            ForEach(EditorModel.tracks(of: part), id: \.name) { track in
                trackRow(icon: icon(track.name), name: track.name, detail: track.detail.components(separatedBy: ", ").dropFirst().joined(separator: " · "))
            }
            if part.camera == nil, part.status == .transferring || part.status == .recording {
                trackRow(icon: "iphone", name: "Camera", detail: part.status == .recording ? "recording" : "on its way", tint: Brand.amber)
            }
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
                if let shown = editor.shown { VideoMenu(path: shown).equatable() }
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

    private var side: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button { tab = item } label: {
                        Caption(text: item.rawValue, colour: tab == item ? Brand.bone : Brand.grey)
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .overlay(alignment: .bottom) { Rectangle().fill(tab == item ? Brand.bone : .clear).frame(height: 2) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }
            Rule()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch tab {
                    case .edit: editPanel
                    case .take: project
                    case .history: history
                    }
                }
                .padding(.bottom, 14)
            }
            .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                accept(providers)
                return true
            }
            Rule()
            editButton.padding(14)
        }
    }

    /// Only what the next edit needs.
    @ViewBuilder private var editPanel: some View {
        if let run = editor.session.running { statusCard(run) }
        SettingsMenu(editor: editor, styleID: editor.session.styleID, harness: editor.harness,
                     modelID: editor.session.model, locked: editor.session.running != nil,
                     addStyle: { addingStyle = true })
            .equatable()
            .padding(.horizontal, 14).padding(.top, 14)
        HStack(spacing: 10) {
            if editor.session.background == .studio {
                Image("StudioPreview")
                    .resizable().scaledToFit().frame(width: 45, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .accessibilityLabel("Live studio with steaming coffee and animated displays")
            }
            Picker("Background", selection: $editor.session.background) {
                ForEach(EditSession.Background.allCases, id: \.self) { background in
                    Text(background.rawValue).tag(background)
                }
            }
            .pickerStyle(.menu)
            .font(Brand.font(12, 500))
            .foregroundStyle(Brand.bone)
        }
        .disabled(editor.session.running != nil || editor.session.queued)
        .padding(.horizontal, 14).padding(.top, 10)
        if let missing = agentProblem {
            Text(missing).font(Brand.font(11, 500)).foregroundStyle(Brand.amber)
                .padding(.horizontal, 14).padding(.top, 6)
        }
        ZStack(alignment: .topLeading) {
            TextEditor(text: $editor.session.notes)
                .font(Brand.font(12.5, 500))
                .scrollContentBackground(.hidden)
                .foregroundStyle(Brand.bone)
                .padding(6)
            if editor.session.notes.isEmpty {
                Text(editor.session.runs.isEmpty ? "Notes for the agent (optional)" : "Follow-up for the next version (optional)")
                    .font(Brand.font(12, 500)).foregroundStyle(Brand.grey.opacity(0.7))
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 84)
        .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
        .padding(.horizontal, 14).padding(.top, 10)
        if !editor.session.open.isEmpty { commentList }
    }

    /// Every edit, newest first, with what it said and where its files are.
    @ViewBuilder private var history: some View {
        if editor.session.runs.isEmpty {
            note("No edits yet.").padding(.top, 16)
        }
        ForEach(editor.session.runs.reversed()) { run in runEntry(run) }
        let sent = editor.session.comments.filter { $0.sentIn != nil }
        if !sent.isEmpty {
            section("Sent comments")
            ForEach(sent.sorted { ($0.video, $0.start) < ($1.video, $1.start) }) { comment in commentRow(comment) }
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
            section("Comments · \(editor.session.open.count)")
            ForEach(editor.session.open.sorted { ($0.video, $0.start) < ($1.video, $1.start) }) { comment in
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

    private func modelName(_ id: String) -> String {
        (AgentModel.claude + AgentHarness.allCases.flatMap { catalog.models(for: $0) }).first { $0.id == id }?.name ?? id
    }

    private func videoName(_ path: String) -> String {
        (editor.sourceVideos + editor.finishedVideos).first { $0.path == path }?.name ?? (path as NSString).lastPathComponent
    }

    /// While it edits: a spinner, what the agent is doing right now, and its latest words.
    private func statusCard(_ run: EditSession.Run) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let quiet = context.date.timeIntervalSince(editor.lastHeard)
            let stuck = !editor.paused && !editor.waiting && quiet > 300
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    if editor.paused {
                        Image(systemName: "pause.fill").font(.system(size: 16)).foregroundStyle(Brand.amber).frame(width: 26, height: 26)
                    } else {
                        Spinner(size: 26, colour: stuck ? Brand.amber : Brand.bone)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Caption(text: editor.paused ? "Paused" : "Editing · \(timecode(context.date.timeIntervalSince(run.started)))",
                                colour: editor.paused ? Brand.amber : Brand.bone)
                        Text(AgentHarness(rawValue: run.harness).map { "\($0.name) · \(modelName(run.model))" } ?? run.model)
                            .font(Brand.font(11, 500)).foregroundStyle(Brand.grey)
                    }
                    Spacer(minLength: 0)
                }
                if editor.paused {
                    Text("The agent's process is stopped, so nothing is happening.")
                        .font(Brand.font(12, 500)).foregroundStyle(Brand.bone)
                        .fixedSize(horizontal: false, vertical: true)
                    smallButton("Resume") { editor.resume() }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(editor.activity ?? "Starting")
                            .font(Brand.font(12.5, 600)).foregroundStyle(Brand.bone)
                            .lineLimit(2)
                        Text(editor.activity == nil ? "Reading the skill and the take"
                             : (editor.waiting ? (editor.wakeAt.map { "looks again at \($0) · " } ?? "") : "")
                                + "for \(timecode(context.date.timeIntervalSince(editor.activitySince)))")
                            .font(Brand.digits(10.5, 500)).foregroundStyle(Brand.grey)
                    }
                    if stuck {
                        Text("No word from the agent for \(Int(quiet / 60)) min. It may be stuck. If this goes on, stop it and edit again.")
                            .font(Brand.font(11.5, 500)).foregroundStyle(Brand.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !editor.lines.isEmpty || run.notes != nil {
                    Button { details.toggle() } label: {
                        HStack(spacing: 4) {
                            Caption(text: details ? "Hide details" : "Details")
                            Image(systemName: details ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Brand.grey)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
                if details, !editor.lines.isEmpty {
                    Rule()
                    ForEach(Array(editor.lines.suffix(6).enumerated()), id: \.offset) { _, line in
                        Text(line).font(Brand.font(11, 500))
                            .foregroundStyle(line.hasPrefix("→") ? Brand.grey : Brand.bone.opacity(0.85))
                            .lineLimit(line.hasPrefix("→") ? 1 : 3)
                            .truncationMode(.tail)
                    }
                }
                if details, let notes = run.notes {
                    Text("Your notes: \(notes)").font(Brand.font(11, 500)).foregroundStyle(Brand.grey)
                        .lineLimit(3).help(notes)
                }
            }
            .padding(14)
            .overlay(Rectangle().strokeBorder(editor.paused || stuck ? Brand.amber.opacity(0.6) : Brand.rule, lineWidth: 1))
            .padding(.horizontal, 14).padding(.top, 14)
        }
    }

    private func runEntry(_ run: EditSession.Run) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Caption(text: "Edit \(run.id) · " + (run.video.map { videoName($0) } ?? run.state.rawValue),
                            colour: run.state == .done ? Brand.green : run.state == .failed ? Brand.red : Brand.bone)
                    Spacer()
                    Text(run.started.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                        .font(Brand.digits(10.5, 500)).foregroundStyle(Brand.grey)
                }
                .padding(.horizontal, 14).padding(.top, 16)
                Text("\(run.style) · \(AgentHarness(rawValue: run.harness)?.name ?? run.harness) · \(modelName(run.model))")
                    .font(Brand.font(11, 500)).foregroundStyle(Brand.grey)
                    .padding(.horizontal, 14)
                if let notes = run.notes {
                    Text("Your notes: \(notes)").font(Brand.font(11.5, 500)).foregroundStyle(Brand.grey)
                        .lineLimit(4).help(notes)
                        .padding(.horizontal, 14)
                }
                if run.state != .running, let text = run.state == .done ? run.summary : run.problem {
                    Text(text).font(Brand.font(12, 500))
                        .foregroundStyle(run.state == .failed ? Brand.red : Brand.bone)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .textSelection(.enabled)
                }
                ForEach(Array((run.id == editor.session.runs.last?.id && run.state != .done ? editor.lines.suffix(3) : []).enumerated()), id: \.offset) { _, line in
                    Text(line).font(Brand.font(11, 500))
                        .foregroundStyle(line.hasPrefix("→") ? Brand.grey : Brand.bone.opacity(0.85))
                        .lineLimit(line.hasPrefix("→") ? 1 : 3)
                        .truncationMode(.tail)
                        .padding(.horizontal, 14)
                }
                HStack(spacing: 6) {
                    if let project = run.project {
                        smallButton("Project folder") { NSWorkspace.shared.open(URL(fileURLWithPath: project)) }
                    }
                    smallButton("Full log") {
                        NSWorkspace.shared.open(editor.editFolder.appendingPathComponent("runs/\(run.id)/log.jsonl"))
                    }
                    if let notes = run.notes, run.state != .done, run.state != .running {
                        smallButton("Use notes again") { editor.session.notes = notes; tab = .edit }
                    }
                }
                .padding(.horizontal, 14).padding(.top, 4)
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
        else if editor.revising != nil {
            title = comments > 0 ? "Revise · \(comments) comment\(comments == 1 ? "" : "s")"
                : !editor.session.newParts.isEmpty ? "Add the new recording" : "Edit again"
        }
        else { title = "Edit" }
        let blocked: String? = if case .blocked(let why) = readiness, !running { why } else { nil }
        let hint: String? = {
            if let problem = editor.problem { return problem }
            if let blocked { return blocked }
            if case .waiting(let why) = readiness, !running { return "\(why). It starts by itself once the take is ready." }
            return nil
        }()
        let about: String = {
            if running { return "It carries on if you close this window. You will be told when it is ready." }
            if let revising = editor.revising {
                let name = editor.finishedVideos.first { $0.path == revising }?.name ?? "the last video"
                if !editor.session.newParts.isEmpty {
                    return "Adds the new recording to \(name), with your comments and notes, as a new version."
                }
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
            .help(about)
            .disabled(blocked != nil)
            .opacity(blocked != nil ? 0.35 : 1)
            if let hint {
                Text(hint).font(Brand.font(11, 500))
                    .foregroundStyle(editor.problem != nil || blocked != nil ? Brand.amber : Brand.grey)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
                if let target = commentTarget {
                    Caption(text: "Comment on \(target)", colour: Brand.bone)
                    TextField("", text: $draft, prompt: Text("What should change here?").foregroundColor(Brand.grey.opacity(0.7)))
                        .textFieldStyle(.plain)
                        .font(Brand.font(13, 500))
                        .foregroundStyle(Brand.bone)
                        .padding(.horizontal, 10).frame(height: 30)
                        .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
                        .onSubmit(addComment)
                    smallButton("Add", action: addComment)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button { selection = nil; point = nil; draft = "" } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Brand.grey)
                            .frame(width: 20, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Cancel comment")
                } else {
                    Caption(text: "Click or drag the frames to comment")
                    Spacer()
                }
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

// A menu closes if its view is rebuilt while it is open, and the editor redraws many times a second:
// the Mac model ticks, the player moves, an agent writes. So each menu is its own view, compared by
// what it shows and rebuilt only when that changes.

/// Style, agent and model, behind one control: the defaults are what most edits want.
private struct SettingsMenu: View, Equatable {
    let editor: EditorModel
    let styleID: String?
    let harness: AgentHarness
    let modelID: String?
    let locked: Bool
    let addStyle: () -> Void
    @ObservedObject private var catalog = AgentCatalog.shared
    @ObservedObject private var styles = StyleStore.shared

    nonisolated static func == (a: SettingsMenu, b: SettingsMenu) -> Bool {
        a.editor === b.editor && a.styleID == b.styleID && a.harness == b.harness
            && a.modelID == b.modelID && a.locked == b.locked
    }

    var body: some View {
        let style = styles.style(editor.session.styleID)
        let models = catalog.models(for: editor.harness)
        let cloud = models.filter { !$0.local }
        let local = models.filter(\.local)
        return Menu {
            Menu("Style: \(style.name)") {
                ForEach(styles.styles) { item in
                    Button(item.id == style.id ? "✓ \(item.name)" : item.name) { editor.session.styleID = item.id }
                }
                Divider()
                Button("Add a style…", action: addStyle)
                if style.id != styles.defaultID {
                    Button("Make \(style.name) the default") { styles.makeDefault(style) }
                    Button("Remove \(style.name)") {
                        styles.remove(style)
                        editor.session.styleID = styles.defaultID
                    }
                }
            }
            Menu("Agent: \(editor.harness.name)") {
                ForEach(AgentHarness.allCases) { harness in
                    Button(catalog.found[harness] == nil ? "\(harness.name) (not installed)"
                           : harness == editor.harness ? "✓ \(harness.name)" : harness.name) {
                        editor.choose(harness: harness, model: nil)
                    }
                    .disabled(catalog.found[harness] == nil)
                }
                Divider()
                Button("Look again") { catalog.refresh() }
            }
            Menu("Model: \(editor.model?.name ?? "none")") {
                if editor.harness == .opencode {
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
            }
        } label: {
            box(style.name, detail: (editor.model?.name ?? "Choose a model") + (editor.model?.local == true ? " · local" : ""))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(locked)
        .help("Style, agent and model")
    }

    private func modelButton(_ model: AgentModel) -> some View {
        Button(model.id == editor.session.model ? "✓ \(model.name)" : model.name) {
            editor.choose(harness: editor.harness, model: model)
        }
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
}

/// What else can be done with the video on show.
private struct VideoMenu: View, Equatable {
    let path: String

    nonisolated static func == (a: VideoMenu, b: VideoMenu) -> Bool { a.path == b.path }

    var body: some View {
        Menu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            Button("Open in QuickTime Player") {
                NSWorkspace.shared.open([URL(fileURLWithPath: path)],
                                        withApplicationAt: URL(fileURLWithPath: "/System/Applications/QuickTime Player.app"),
                                        configuration: .init())
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.bone)
                .frame(width: 28, height: 24).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("More for this video")
        .accessibilityLabel("More")
    }
}

/// Adds a style: a name, the skill that edits in it, and anything to add to that skill.
private struct StyleSheet: View, Equatable {
    let skills: [String]
    let chosen: (EditStyle) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var skill = ""
    @State private var instructions = ""

    nonisolated static func == (a: StyleSheet, b: StyleSheet) -> Bool { a.skills == b.skills }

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
