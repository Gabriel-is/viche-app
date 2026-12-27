import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

/// The push the server sends (docs/api.md "Push"), read defensively.
public struct PushPayload: Equatable, Sendable {
    public var roomId: String
    public var seq: Int?
    public var messageId: String?
    public var threadRoot: String?
    public var mention: Bool
    public var roomKind: RoomKind?

    public init?(userInfo: [AnyHashable: Any]) {
        guard let room = userInfo["room_id"] as? String, !room.isEmpty, room.count <= 64 else { return nil }
        roomId = room
        seq = (userInfo["seq"] as? Int) ?? (userInfo["seq"] as? NSNumber)?.intValue
        messageId = userInfo["message_id"] as? String
        threadRoot = (userInfo["thread_root"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        mention = (userInfo["mention"] as? Bool) ?? false
        roomKind = (userInfo["room_kind"] as? String).flatMap(RoomKind.init(rawValue:))
    }

    public var deepLink: DeepLink { .room(roomId, thread: threadRoot) }
}

public enum VicheNotifications {
    public static let category = "VICHE_MESSAGE"
    public static let replyAction = "REPLY"
    public static let markReadAction = "MARK_READ"

    #if canImport(UserNotifications)
    /// Reply inline and Mark read, on every Viche notification.
    public static func categories() -> Set<UNNotificationCategory> {
        let reply = UNTextInputNotificationAction(identifier: replyAction, title: "Reply", options: [.authenticationRequired],
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        let read = UNNotificationAction(identifier: markReadAction, title: "Mark read", options: [])
        return [UNNotificationCategory(identifier: category, actions: [reply, read], intentIdentifiers: [], options: [])]
    }

    /// Runs a notification action. Returns where to go if the person tapped the notification itself.
    @MainActor
    public static func handle(_ response: UNNotificationResponse, store: VicheStore) async -> DeepLink? {
        guard let p = PushPayload(userInfo: response.notification.request.content.userInfo) else { return nil }
        switch response.actionIdentifier {
        case replyAction:
            if let text = (response as? UNTextInputNotificationResponse)?.userText {
                await store.reply(fromNotification: p.roomId, thread: p.threadRoot, text: text)
            }
            if let seq = p.seq { await store.markRead(room: p.roomId, seq: seq) }
            return nil
        case markReadAction:
            if let seq = p.seq { await store.markRead(room: p.roomId, seq: seq) }
            return nil
        case UNNotificationDismissActionIdentifier:
            return nil
        default:
            return p.deepLink
        }
    }
    #endif
}
