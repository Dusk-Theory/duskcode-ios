// Line diff and unified patches of two project inventories.
import Foundation

public struct LineDiffer: Differ {
    public init() {}

    public func compare(before: [String: String], after: [String: String], partial: Bool) -> Changes {
        var paths = Set(before.keys)
        paths.formUnion(after.keys)
        // BTreeMap order: byte-wise on UTF-8.
        let sorted = paths.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        var changes = Changes(files: [], partial: partial)
        var remaining = 24000
        for path in sorted {
            let old = before[path]
            let new = after[path]
            if old == new { continue }
            if remaining == 0 || changes.files.count == 40 {
                changes.partial = true
                break
            }
            let kind = old == nil ? "added" : (new == nil ? "deleted" : "modified")
            let diff = LineDiff(old: old ?? "", new: new ?? "")
            let raw = diff.unified(context: 3)
            let limit = min(remaining, 10000)
            let scalars = raw.unicodeScalars
            let truncated = scalars.count > limit
            var patch = raw
            if truncated {
                var view = String.UnicodeScalarView()
                view.append(contentsOf: scalars.prefix(limit))
                patch = String(view)
            }
            remaining -= patch.unicodeScalars.count
            changes.files.append(FileDiff(path: path, kind: kind, added: diff.added, removed: diff.removed,
                                          patch: patch, truncated: truncated))
        }
        return changes
    }
}

/// Line tokens keep their terminators, as similar's `diff_lines` does.
struct LineDiff {
    enum Tag { case equal, delete, insert }
    struct Op { var tag: Tag; var oldIndex: Int; var newIndex: Int }

    let oldLines: [String]
    let newLines: [String]
    let ops: [Op]
    var added: Int { ops.reduce(0) { $0 + ($1.tag == .insert ? 1 : 0) } }
    var removed: Int { ops.reduce(0) { $0 + ($1.tag == .delete ? 1 : 0) } }

    init(old: String, new: String) {
        oldLines = Self.split(old)
        newLines = Self.split(new)
        ops = Self.myers(oldLines, newLines)
    }

    static func split(_ text: String) -> [String] {
        var lines: [String] = []
        var line = String.UnicodeScalarView()
        for s in text.unicodeScalars {
            line.append(s)
            if s == "\n" {
                lines.append(String(line))
                line = String.UnicodeScalarView()
            }
        }
        if !line.isEmpty { lines.append(String(line)) }
        return lines
    }

    static func myers(_ a: [String], _ b: [String]) -> [Op] {
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let ao = Array(a[prefix..<(a.count - suffix)])
        let bo = Array(b[prefix..<(b.count - suffix)])
        var ops: [Op] = (0..<prefix).map { Op(tag: .equal, oldIndex: $0, newIndex: $0) }
        for op in middle(ao, bo) {
            ops.append(Op(tag: op.tag, oldIndex: op.oldIndex + prefix, newIndex: op.newIndex + prefix))
        }
        for k in 0..<suffix {
            ops.append(Op(tag: .equal, oldIndex: a.count - suffix + k, newIndex: b.count - suffix + k))
        }
        return ops
    }

    /// Myers O(ND); when the edit distance grows past the cap the remainder is a plain replace.
    private static func middle(_ a: [String], _ b: [String]) -> [Op] {
        let n = a.count, m = b.count
        if n == 0 { return (0..<m).map { Op(tag: .insert, oldIndex: 0, newIndex: $0) } }
        if m == 0 { return (0..<n).map { Op(tag: .delete, oldIndex: $0, newIndex: 0) } }
        let maxD = min(n + m, 2000)
        let offset = maxD + 1
        var v = [Int](repeating: 0, count: 2 * maxD + 3)
        var trace: [[Int]] = []
        var found = -1
        search: for d in 0...maxD {
            trace.append(v)
            var k = -d
            while k <= d {
                var x: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                    x = v[offset + k + 1]
                } else {
                    x = v[offset + k - 1] + 1
                }
                var y = x - k
                while x < n, y < m, a[x] == b[y] { x += 1; y += 1 }
                v[offset + k] = x
                if x >= n, y >= m { found = d; break search }
                k += 2
            }
        }
        if found < 0 {
            return (0..<n).map { Op(tag: .delete, oldIndex: $0, newIndex: 0) }
                + (0..<m).map { Op(tag: .insert, oldIndex: n, newIndex: $0) }
        }
        var rev: [Op] = []
        var x = n, y = m
        var d = found
        while d > 0 {
            let vv = trace[d]
            let k = x - y
            let prevK: Int
            if k == -d || (k != d && vv[offset + k - 1] < vv[offset + k + 1]) { prevK = k + 1 } else { prevK = k - 1 }
            let prevX = vv[offset + prevK]
            let prevY = prevX - prevK
            while x > prevX, y > prevY {
                x -= 1; y -= 1
                rev.append(Op(tag: .equal, oldIndex: x, newIndex: y))
            }
            if x == prevX {
                y -= 1
                rev.append(Op(tag: .insert, oldIndex: x, newIndex: y))
            } else {
                x -= 1
                rev.append(Op(tag: .delete, oldIndex: x, newIndex: y))
            }
            d -= 1
        }
        while x > 0, y > 0 {
            x -= 1; y -= 1
            rev.append(Op(tag: .equal, oldIndex: x, newIndex: y))
        }
        // Within a changed region put deletions before insertions.
        var out = Array(rev.reversed())
        var i = 0
        while i < out.count {
            if out[i].tag == .equal { i += 1; continue }
            var j = i
            while j < out.count, out[j].tag != .equal { j += 1 }
            let region = out[i..<j]
            out.replaceSubrange(i..<j, with: region.filter { $0.tag == .delete } + region.filter { $0.tag == .insert })
            i = j
        }
        return out
    }

    func unified(context: Int) -> String {
        let changed = ops.indices.filter { ops[$0].tag != .equal }
        guard !changed.isEmpty else { return "" }
        var groups: [(Int, Int)] = []
        var start = changed[0], end = changed[0]
        for idx in changed.dropFirst() {
            if idx - end - 1 > 2 * context {
                groups.append((start, end)); start = idx
            }
            end = idx
        }
        groups.append((start, end))

        var out = ""
        for (first, last) in groups {
            let lo = max(first - context, 0)
            let hi = min(last + context, ops.count - 1)
            let slice = ops[lo...hi]
            let oldLen = slice.filter { $0.tag != .insert }.count
            let newLen = slice.filter { $0.tag != .delete }.count
            let oldStart = slice.first(where: { $0.tag != .insert })?.oldIndex ?? (slice.first?.oldIndex ?? 0)
            let newStart = slice.first(where: { $0.tag != .delete })?.newIndex ?? (slice.first?.newIndex ?? 0)
            out += "@@ -\(Self.range(oldStart, oldLen)) +\(Self.range(newStart, newLen)) @@\n"
            for op in slice {
                let line: String
                let sign: String
                switch op.tag {
                case .equal: sign = " "; line = oldLines[op.oldIndex]
                case .delete: sign = "-"; line = oldLines[op.oldIndex]
                case .insert: sign = "+"; line = newLines[op.newIndex]
                }
                out += sign + line
                if !line.hasSuffix("\n") { out += "\n" }
            }
        }
        return out
    }

    private static func range(_ start: Int, _ len: Int) -> String {
        var begin = start + 1
        if len == 1 { return "\(begin)" }
        if len == 0 { begin -= 1 }
        return "\(begin),\(len)"
    }
}
