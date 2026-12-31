import Foundation

struct Project: Codable, Identifiable, Hashable, Sendable {
    let id, name: String
}

struct ProjectList: Decodable, Sendable {
    let projects: [Project]
    let mobileMedia: Bool?
}

struct Conversation: Decodable, Identifiable, Hashable, Sendable {
    let id, title: String
    let status, preview: String?

    var summary: String {
        (preview ?? "").replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
    }
}

struct SessionPage: Decodable, Sendable {
    let sessions: [Conversation]
    let cursor: String?
}

struct Message: Decodable, Equatable, Sendable {
    let id: String?
    let role, text: String
    let attachments: Int?
    let files: [String]?

    var fromMe: Bool { role == "user" }

    var manifest: [String] {
        guard role == "assistant", let id, !id.isEmpty, let files else { return [] }
        var seen = Set<String>()
        return files.prefix(40).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

struct Decision: Decodable, Equatable, Identifiable, Sendable {
    let id, question: String
    let options: [String]

    struct Option: Identifiable, Equatable, Sendable {
        let id: Int
        let label: String
    }

    /// Preserve original option indices when the model includes its own "other".
    var choices: [Option] {
        let pattern = #"(?i)^(?:其他|其它|other)\s*(?:[（(](?:请说明|请填写|自定义|请补充|请指定|please specify)[)）])?[:：…]*$"#
        return options.prefix(4).enumerated().compactMap { i, label in
            guard !label.trimmed.isEmpty,
                  label.trimmed.range(of: pattern, options: .regularExpression) == nil else { return nil }
            return Option(id: i, label: label)
        }
    }

    enum Answer: Equatable, Sendable {
        case option(Int)
        case custom(String)
    }

    func fields(for answer: Answer) throws -> [String: String] {
        switch answer {
        case .option(let index) where choices.contains(where: { $0.id == index }):
            return ["index": String(index)]
        case .custom(let text) where (1...4000).contains(text.trimmed.utf16.count):
            return ["customText": text.trimmed]
        default:
            throw LinkError.message("请选择一项或填写 1 至 4000 字的回答。")
        }
    }
}

struct Snapshot: Decodable, Equatable, Sendable {
    let title: String
    let status: String
    let messages: [Message]
    let run: String?
    let progress, failure: String?
    let tools: Int?
    let older: Bool?
    let decision: Decision?
    let version: String?
    let mobileMedia: Bool?
    let supportsDecision: Bool

    enum CodingKeys: CodingKey {
        case title, status, messages, run, progress, failure, tools, older, decision, version, mobileMedia
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        status = try c.decode(String.self, forKey: .status)
        messages = try c.decode([Message].self, forKey: .messages)
        let active = try c.decodeIfPresent(String.self, forKey: .run)
        run = active?.isEmpty == false ? active : nil
        progress = try c.decodeIfPresent(String.self, forKey: .progress)
        failure = try c.decodeIfPresent(String.self, forKey: .failure)
        tools = try c.decodeIfPresent(Int.self, forKey: .tools)
        older = try c.decodeIfPresent(Bool.self, forKey: .older)
        decision = run == nil ? nil : try c.decodeIfPresent(Decision.self, forKey: .decision)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        mobileMedia = try c.decodeIfPresent(Bool.self, forKey: .mobileMedia)
        supportsDecision = c.contains(.decision)
    }
}
