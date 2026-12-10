import Foundation

/// Reads an append-only JSON-lines log without ever loading the whole file.
///
/// Claude Code transcripts can grow past a gigabyte, so the first read walks backwards from the end
/// in chunks and stops at the first line older than `stopBefore` (today's start). After that only the
/// bytes appended since the last read are parsed.
final class LogTail {
    let url: URL
    private(set) var offset: UInt64 = 0
    private var partial = Data()
    private(set) var size: UInt64 = 0
    private(set) var modified = Date.distantPast

    /// Only lines containing one of these byte strings are parsed; the rest (some are megabytes of
    /// request data) are skipped without decoding.
    private let wanted: [Data]

    init(url: URL, wanted: [String]) {
        self.url = url
        self.wanted = wanted.map { Data($0.utf8) }
    }

    /// Size and modification time, from one stat() call.
    @discardableResult
    func stat() -> Bool {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        size = (a[.size] as? NSNumber)?.uint64Value ?? 0
        modified = (a[.modificationDate] as? Date) ?? .distantPast
        return true
    }

    /// First read: hands lines to `visit` newest first until it returns false or the file start.
    /// Afterwards `readNew` continues from the end of the file.
    func readBackwards(chunk: Int = 1 << 20, limit: UInt64 = 256 << 20, _ visit: ([String: Any]) -> Bool) {
        guard stat(), let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        let end = size
        var pos = end
        var carry = Data()   // the start of a line whose beginning is in an earlier chunk
        var read: UInt64 = 0
        var stop = false
        while pos > 0, read < limit, !stop { autoreleasepool {
            let n = min(UInt64(chunk), pos)
            pos -= n
            read += n
            try? h.seek(toOffset: pos)
            guard var data = try? h.read(upToCount: Int(n)) else { stop = true; return }
            data.append(carry)
            // Everything before the first newline may be the tail of an earlier line: keep it for later.
            var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
            carry = pos > 0 ? Data(lines.removeFirst()) : Data()
            // On the first (newest) chunk, a last line without its newline is still being written.
            if read == n, let last = lines.last, !last.isEmpty { partial = Data(last); lines.removeLast() }
            for line in lines.reversed() where !line.isEmpty {
                guard let o = parse(Data(line)) else { continue }
                if !visit(o) { stop = true; return }
            }
        } }
        offset = end
    }

    /// Lines appended since the last read, oldest first.
    func readNew() -> [[String: Any]] {
        guard stat() else { return [] }
        if size < offset { offset = 0; partial = Data() }     // truncated or replaced
        guard size > offset, let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        try? h.seek(toOffset: offset)
        guard let data = try? h.read(upToCount: Int(min(size - offset, 64 << 20))) else { return [] }
        offset += UInt64(data.count)
        var buf = partial
        buf.append(data)
        var lines = buf.split(separator: 0x0A, omittingEmptySubsequences: false)
        partial = Data(lines.removeLast())
        return lines.compactMap { $0.isEmpty ? nil : parse(Data($0)) }
    }

    private func parse(_ line: Data) -> [String: Any]? {
        if !wanted.isEmpty, !wanted.contains(where: { line.range(of: $0) != nil }) { return nil }
        // A tool result carrying a screenshot or a big file can be megabytes. Decoding it would cost
        // real CPU for nothing: only its ids and timestamps matter, so pick those out directly.
        if line.count > 256 << 10, line.range(of: Data(#""type":"user""#.utf8)) != nil { return skim(line) }
        return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    private static let q = UInt8(ascii: "\"")

    /// The first `"key":"value"` in the line. Keys inside strings are escaped (\"), so they don't match.
    private func value(_ key: String, in line: Data, from start: Data.Index? = nil) -> (String, Data.Index)? {
        let needle = Data("\"\(key)\":\"".utf8)
        guard let r = line.range(of: needle, in: (start ?? line.startIndex)..<line.endIndex),
              let end = line[r.upperBound...].firstIndex(of: Self.q) else { return nil }
        return (String(decoding: line[r.upperBound..<end], as: UTF8.self), end)
    }

    private func skim(_ line: Data) -> [String: Any] {
        var o: [String: Any] = ["type": "user"]
        for key in ["sessionId", "cwd", "timestamp"] { if let (v, _) = value(key, in: line) { o[key] = v } }
        if line.range(of: Data(#""isSidechain":true"#.utf8)) != nil { o["isSidechain"] = true }
        var content: [[String: Any]] = []
        var from: Data.Index? = nil
        while let (id, end) = value("tool_use_id", in: line, from: from) {
            content.append(["type": "tool_result", "tool_use_id": id])
            from = end
        }
        o["message"] = ["content": content]
        return o
    }
}
