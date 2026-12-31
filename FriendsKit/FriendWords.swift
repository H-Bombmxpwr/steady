import Foundation

// What friends send each other, as SteadyServer/docs/content.md has it. The
// notification extension reads these too.

/// A photo on the server, and the key that opens it.
struct PhotoRef: Codable, Equatable, Hashable {
    var id: String
    var key: String
    var width: Int
    var height: Int
}

struct MessageBody: Codable, Equatable {
    var text: String
    /// `cheer`, `nudge` or `challenge`.
    var kind: String
    var topic: String?
    /// The sender's own name, for a notification before their status arrives.
    var name: String
    var photo: PhotoRef?

    init(text: String, kind: String = "cheer", topic: String? = nil, name: String = "", photo: PhotoRef? = nil) {
        self.text = text; self.kind = kind; self.topic = topic; self.name = name; self.photo = photo
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "cheer"
        topic = try c.decodeIfPresent(String.self, forKey: .topic)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        photo = try c.decodeIfPresent(PhotoRef.self, forKey: .photo)
    }

    /// The notification's title.
    func headline(from name: String, group: String?) -> String {
        if let group { return "\(name) in \(group)" }
        switch topic {
        case "workout": return "\(name) sent you a workout"
        case "session": return "Training with \(name)"
        case "coach": return "Coaching with \(name)"
        case "post": return "\(name), on your feed"
        default: break
        }
        switch kind {
        case "nudge": return "\(name) nudged you"
        case "challenge": return "\(name) challenged you"
        default: return name
        }
    }
    var shown: String { text.isEmpty && photo != nil ? "Sent a photo 📷" : text }
}

/// Sent once, when it happens: a notification and nothing more.
struct NewsBody: Codable, Equatable {
    static let closed = "closed", streak = "streak"
    var name: String
    var event: String
    var days: Int?

    var title: String {
        event == Self.streak ? "\(name) hit a \(days ?? 0)-day streak 🔥" : "\(name) closed every goal today 🎉"
    }
    var body: String { event == Self.streak ? "Tell them it shows." : "Send them a cheer, or go close yours." }
}

/// A group's own box.
struct GroupRecord: Codable, Equatable { var name: String }
