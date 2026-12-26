import AVFoundation

/// Efekt Audio Unit zainstalowany w systemie.
public struct PluginInfo: Identifiable, Equatable, Sendable {
    public var type, subtype, manufacturer: UInt32
    public var name: String
    public var maker: String

    public init(type: UInt32, subtype: UInt32, manufacturer: UInt32, name: String, maker: String) {
        (self.type, self.subtype, self.manufacturer, self.name, self.maker) = (type, subtype, manufacturer, name, maker)
    }

    public var id: String { "\(type).\(subtype).\(manufacturer)" }

    public static func installed() -> [PluginInfo] {
        [kAudioUnitType_Effect, kAudioUnitType_MusicEffect].flatMap { type in
            AVAudioUnitComponentManager.shared().components(matching: AudioComponentDescription(
                componentType: type, componentSubType: 0, componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0))
        }
        .filter { $0.audioComponentDescription.componentSubType != FXUnit.id.componentSubType }   // nasze wbudowane efekty
        .map {
            let d = $0.audioComponentDescription
            return PluginInfo(type: d.componentType, subtype: d.componentSubType, manufacturer: d.componentManufacturer,
                              name: $0.name, maker: $0.manufacturerName)
        }
        .sorted { ($0.maker, $0.name) < ($1.maker, $1.name) }
    }
}

/// Wtyczka dodana przez użytkownika; kolejność na liście to kolejność w torze.
public struct Plugin: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var type, subtype, manufacturer: UInt32
    public var name: String
    public var enabled = true
    public var state: Data?          // ustawienia wtyczki (plist)

    public init(_ info: PluginInfo) {
        (type, subtype, manufacturer, name) = (info.type, info.subtype, info.manufacturer, info.name)
    }

    var component: AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subtype, componentManufacturer: manufacturer,
                                  componentFlags: 0, componentFlagsMask: 0)
    }
}
