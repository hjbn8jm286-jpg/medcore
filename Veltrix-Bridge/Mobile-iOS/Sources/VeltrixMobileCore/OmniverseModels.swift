import Foundation

public enum VeltrixPlatform: String, Codable, Sendable {
    case iphone, ipad, macos, telegram, other
}

public struct DeviceRegistration: Codable, Sendable {
    public var deviceId: String
    public var platform: VeltrixPlatform
}

public struct SharedTaskRef: Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var status: String
}
