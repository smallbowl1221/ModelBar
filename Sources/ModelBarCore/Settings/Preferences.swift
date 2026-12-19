import Foundation

public struct Preferences: Codable, Equatable, Sendable {
    public enum Language: String, Codable, CaseIterable, Sendable { case traditionalChinese, english }
    public enum Appearance: String, Codable, CaseIterable, Sendable { case system, light, dark }
    public enum MenuFormat: String, Codable, CaseIterable, Sendable { case text, compact, icon }

    public var showGPU = true
    public var showRAM = true
    public var showPressure = true
    public var menuFormat: MenuFormat = .icon
    public var systemInterval = 3
    public var serviceInterval = 24
    public var notifyPressure = false
    public var language: Language = .traditionalChinese
    public var appearance: Appearance = .system
    private var overrides: [ProviderKind: ProviderSettings] = [:]

    public init() {}

    public func provider(_ kind: ProviderKind) -> ProviderSettings {
        overrides[kind] ?? ProviderSettings(port: kind.defaultPort)
    }

    public mutating func setProvider(_ kind: ProviderKind, _ setting: ProviderSettings) {
        overrides[kind] = setting
    }

    public mutating func normalize() {
        systemInterval = min(60, max(1, systemInterval))
        serviceInterval = min(300, max(5, serviceInterval))
    }
}
