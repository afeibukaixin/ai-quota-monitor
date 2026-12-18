import Foundation

// Foundation 负责解析 JSON。只定位顶层 statusLine 的字节范围，避免重排整个用户配置，
// 或在重新序列化时改变无关的数值、转义和缩进。
struct StatusLineDocument {
    let data: Data
    let fields: [String: Any]
    private let insertion: Int
    private var entry: Range<Int>?
    private var value: Range<Int>?

    init(_ source: Data?) throws {
        let data = source ?? Data("{}\n".utf8)
        guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let start = data.firstIndex(of: 123) else { throw IntegrationError.unsupported }
        self.data = data
        self.fields = fields
        self.insertion = start + 1
        guard fields["statusLine"] != nil else { return }

        var depth = 0, inString = false, escaped = false
        var begin = start + 1, colon: Int?, previousComma: Int?
        for i in data.indices where i > start {
            let byte = data[i]
            if inString {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { inString = false }
                continue
            }
            if byte == 34 { inString = true; continue }
            if byte == 123 || byte == 91 { depth += 1; continue }
            if depth > 0 {
                if byte == 125 || byte == 93 { depth -= 1 }
                continue
            }
            if byte == 58 { colon = i }
            guard byte == 44 || byte == 125 else { continue }
            if let colon, let key = try? JSONDecoder().decode(String.self, from: data[begin..<colon]),
               key == "statusLine" {
                guard entry == nil else { throw IntegrationError.unsupported }
                var end = i
                while end > colon + 1 && [9, 10, 13, 32].contains(data[end - 1]) { end -= 1 }
                entry = byte == 44 ? begin..<(i + 1) : (previousComma ?? begin)..<end
                value = (colon + 1)..<end
            }
            previousComma = i
            begin = i + 1
            colon = nil
        }
        guard value != nil else { throw IntegrationError.unsupported }
    }

    var original: String? {
        value.map { data.subdata(in: $0).base64EncodedString() }
    }

    func installing(_ line: [String: Any]) throws -> Data {
        let encoded = try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes])
        var output = data
        if let value {
            output.replaceSubrange(value, with: encoded)
        } else {
            let comma = fields.isEmpty ? "" : ","
            let field = Data("\"statusLine\":".utf8) + encoded + Data(comma.utf8)
            output.insert(contentsOf: field, at: insertion)
        }
        return output
    }

    func restoring(_ original: String?) throws -> Data {
        guard let entry, let value else { throw IntegrationError.conflict }
        var output = data
        if let original {
            guard let bytes = Data(base64Encoded: original) else { throw IntegrationError.conflict }
            output.replaceSubrange(value, with: bytes)
        } else {
            output.removeSubrange(entry)
        }
        return output
    }
}
