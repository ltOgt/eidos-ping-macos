import Foundation

struct Ping {
    let ts: String
    let name: String
    let type: String
    let tldr: String
    let hostApp: String
    let cwd: String
}

/// Tails ~/Library/Application Support/eidos/pings.jsonl for new ping records,
/// emitting each as a Ping via `onNewPing`. Also exposes `recentPings(limit:)`
/// for the initial seed.
class PingStore {
    private let queueURL: URL
    private var bytePosition: UInt64 = 0
    private var carriedLine: String = ""
    private var source: DispatchSourceFileSystemObject?
    private var fileDescriptor: Int32 = -1

    var onNewPing: ((Ping) -> Void)?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("eidos")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        queueURL = dir.appendingPathComponent("pings.jsonl")
        if !FileManager.default.fileExists(atPath: queueURL.path) {
            FileManager.default.createFile(atPath: queueURL.path, contents: nil)
        }
    }

    func recentPings(limit: Int) -> [Ping] {
        guard let data = try? Data(contentsOf: queueURL),
              let str = String(data: data, encoding: .utf8) else {
            return []
        }
        let lines = str.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let last = lines.suffix(limit)
        // Newest first (last appended is the most recent)
        return last.compactMap(Self.parse).reversed()
    }

    func start() {
        // Seek to current end of file so we only fire callbacks for new appends.
        if let attrs = try? FileManager.default.attributesOfItem(atPath: queueURL.path),
           let size = attrs[.size] as? UInt64 {
            bytePosition = size
        }

        let fd = open(queueURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        fileDescriptor = fd

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename],
            queue: DispatchQueue.global(qos: .utility)
        )
        src.setEventHandler { [weak self] in
            guard let self = self else { return }
            let mask = src.data
            if mask.contains(.delete) || mask.contains(.rename) {
                // File rotated/replaced (e.g. ping.sh trimmed it). Re-open.
                self.reopen()
                return
            }
            self.readNewLines()
        }
        src.setCancelHandler { [weak self] in
            if let fd = self?.fileDescriptor, fd >= 0 {
                close(fd)
            }
        }
        src.resume()
        source = src
    }

    private func reopen() {
        source?.cancel()
        source = nil
        bytePosition = 0
        carriedLine = ""
        // Small delay so the new file lands before we re-stat.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.start()
            self?.readNewLines()
        }
    }

    private func readNewLines() {
        guard let data = try? Data(contentsOf: queueURL) else { return }
        let total = UInt64(data.count)
        if total < bytePosition {
            bytePosition = 0
            carriedLine = ""
        }
        if total == bytePosition { return }
        let new = data.subdata(in: Int(bytePosition)..<Int(total))
        bytePosition = total
        guard let chunk = String(data: new, encoding: .utf8) else { return }
        let combined = carriedLine + chunk
        let parts = combined.components(separatedBy: "\n")
        carriedLine = parts.last ?? ""
        let completeLines = parts.dropLast().filter { !$0.isEmpty }
        for line in completeLines {
            if let ping = Self.parse(line) {
                onNewPing?(ping)
            }
        }
    }

    static func parse(_ line: String) -> Ping? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return Ping(
            ts: obj["ts"] as? String ?? "",
            name: obj["name"] as? String ?? "",
            type: obj["type"] as? String ?? "",
            tldr: obj["tldr"] as? String ?? "",
            hostApp: obj["host_app"] as? String ?? "",
            cwd: obj["cwd"] as? String ?? ""
        )
    }
}
