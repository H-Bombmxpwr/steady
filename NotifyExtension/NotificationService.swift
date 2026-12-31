import UserNotifications

/// Opens a friend's message on the phone and puts what it says in the
/// notification. What came from the server only says there is one.
final class NotificationService: UNNotificationServiceExtension {
    private var deliver: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent, let push = FriendPush(content.userInfo) else {
            return contentHandler(request.content)
        }
        deliver = contentHandler
        self.content = content
        fill(content, push)
        finish()
    }

    private func fill(_ content: UNMutableNotificationContent, _ push: FriendPush) {
        let known = FriendsHandoff.load()
        let name = push.from.flatMap { known.names[$0] }
        if let name { content.title = name }
        content.categoryIdentifier = push.group == nil && push.category != "update" ? "friendMessage" : ""
        guard push.category == "message" || push.category == "nudge" || push.category == "update",
              let secrets = try? FriendKeychain.secrets(), let data = push.open(secrets, keys: known.keys) else { return }
        if push.category == "update" {
            guard let news = try? JSONDecoder().decode(NewsBody.self, from: data) else { return }
            content.title = news.title
            content.body = news.body
            // Quiet rather than gone: iOS shows every push it's given.
            if !(news.event == NewsBody.streak ? known.streaks : known.closed) { content.sound = nil; content.interruptionLevel = .passive }
            return
        }
        guard let body = try? JSONDecoder().decode(MessageBody.self, from: data) else { return }
        let who = name ?? (body.name.isEmpty ? "A friend" : body.name)
        content.title = body.headline(from: who, group: push.group.flatMap { known.groups[$0] })
        if !known.hideText { content.body = body.shown }
    }

    private func finish() {
        if let content { deliver?(content) }
        deliver = nil
    }
    override func serviceExtensionTimeWillExpire() { finish() }
}
