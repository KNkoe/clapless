import Foundation

/// The take folders under ~/Movies/Clapless. Safe to use from any queue.
final class TakeLibrary: @unchecked Sendable {
    let root: URL
    private let lock = NSLock()
    private var records: [String: TakeRecord] = [:]
    private var missingLocal: Set<String> = []
    private var missingFile: DeletedTakes { DeletedTakes(file: root.appendingPathComponent(".missing-local.json")) }
    private var deleted: DeletedTakes { DeletedTakes(file: root.appendingPathComponent(".deleted.json")) }

    /// Called on the main queue with every take, newest first.
    var onChange: (([TakeRecord]) -> Void)?

    init(root: URL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Clapless")) {
        self.root = root
        missingLocal = missingFile.all()
    }

    func folder(_ take: String) -> URL { root.appendingPathComponent(take) }
    /// Pieces of the camera file while they are on their way.
    func incoming(_ take: String) -> TakeDirectory { TakeDirectory(url: folder(take).appendingPathComponent(".incoming")) }

    func load() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        refreshLocalFolders()
        // A take still marked as recording was cut off: the app quit or the Mac stopped.
        for record in all() where record.status == .recording {
            update(record.take) {
                $0.status = .transferring
                $0.warn("Clapless on the Mac closed during this take")
            }
        }
        publish()
    }

    func containsFolder(_ take: String) -> Bool {
        TakeRemoval.localFolderExists(take, in: root)
    }

    /// Forget externally removed folders without requesting deletion of the phone's backup.
    /// Import restored folders, including a take returned from Trash, without restarting the app.
    func refreshLocalFolders() {
        let changed = lock.withLock { () -> Bool in
            let folders: [URL]
            do {
                folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            } catch {
                // A missing root means no local projects. Do not purge records on a mere
                // permission or transient read error.
                guard (error as NSError).code == NSFileReadNoSuchFileError ||
                      (error as NSError).code == NSFileNoSuchFileError else { return false }
                let hadRecords = !records.isEmpty
                missingLocal.formUnion(records.keys)
                records.removeAll()
                return hadRecords
            }
            let before = records
            let oldMissing = missingLocal
            for id in Array(records.keys) where !containsFolder(id) {
                records[id] = nil
                missingLocal.insert(id)
            }
            for folder in folders {
                let id = folder.lastPathComponent
                guard containsFolder(id), records[id] == nil,
                      let data = try? Data(contentsOf: folder.appendingPathComponent("take.json")),
                      let record = try? Coding.decoder.decode(TakeRecord.self, from: data),
                      record.take == id else { continue }
                records[id] = record
                missingLocal.remove(id)
                if deleted.all().contains(id) { try? deleted.remove(id) }
            }
            if oldMissing != missingLocal {
                do { try missingFile.replace(with: missingLocal) }
                catch { NSLog("Clapless: could not remember missing local folders: \(error)") }
            }
            return before != records
        }
        if changed { publish() }
    }

    /// Stale phone manifests must not recreate a folder the user removed in Finder.
    /// New phone-only takes (never seen locally) can still be downloaded normally.
    func allowsIncoming(_ take: String) -> Bool {
        lock.withLock {
            if containsFolder(take) { return true }
            return records[take] == nil && !missingLocal.contains(take)
        }
    }

    func all() -> [TakeRecord] {
        lock.withLock { records.values.filter { containsFolder($0.take) }.sorted { $0.created > $1.created } }
    }

    func record(_ take: String) -> TakeRecord? {
        lock.withLock { containsFolder(take) ? records[take] : nil }
    }

    @discardableResult
    func create(_ take: String, created: Date, status: TakeRecord.Status) throws -> TakeRecord {
        guard isSafeTakeID(take) else { throw RecorderError("Invalid take name.") }
        let record = TakeRecord(take: take, created: created, status: status)
        try lock.withLock {
            guard !missingLocal.contains(take) else { throw RecorderError("The local take folder was removed.") }
            try FileManager.default.createDirectory(at: folder(take), withIntermediateDirectories: true)
            guard containsFolder(take) else { throw RecorderError("The take is not a local folder.") }
            try write(record)
            records[take] = record
        }
        publish()
        return record
    }

    func update(_ take: String, _ change: (inout TakeRecord) -> Void) {
        lock.withLock {
            guard containsFolder(take), var record = records[take] else { return }
            change(&record)
            records[take] = record
            do { try write(record) } catch { NSLog("Clapless: could not save take.json for \(take): \(error)") }
        }
        publish()
    }

    /// Remove the take's folder from this Mac and remember that the iPhone's copy has to go too.
    func delete(_ take: String, toTrash: Bool) throws {
        try lock.withLock {
            guard containsFolder(take) else { throw RecorderError("The local folder no longer exists.") }
            try TakeRemoval.remove(take, from: root, toTrash: toTrash)
            records[take] = nil
            do { try deleted.add(take) } catch {
                NSLog("Clapless: the iPhone copy of \(take) will stay: \(error)")
            }
        }
        publish()
    }

    /// Deleted takes the iPhone has not confirmed. One put back from the Trash is no longer wanted gone.
    func awaitingPhoneDelete() -> [String] {
        lock.withLock {
            deleted.all().filter { !FileManager.default.fileExists(atPath: folder($0).path) }.sorted()
        }
    }

    func phoneDeleted(_ take: String) {
        lock.withLock { try? deleted.remove(take) }
        publish()
    }

    private func write(_ record: TakeRecord) throws {
        try TakeRecord.encoder.encode(record)
            .write(to: folder(record.take).appendingPathComponent("take.json"), options: .atomic)
    }

    private func publish() {
        DispatchQueue.main.async { self.onChange?(self.all()) }
    }
}
