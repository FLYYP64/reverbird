/// Ustawienia efektów; wartości domyślne nie zmieniają dźwięku.
public struct Effects: Codable, Equatable, Sendable {
    public var echo: Float = 0        // 0…1
    public var reverb: Float = 0      // 0…1
    public var chorus: Float = 0      // 0…1
    public var flanger: Float = 0     // 0…1
    public var enhancer: Float = 0    // 0…1
    public var bass: Float = 0        // 0…12 dB
    public var tempo: Float = 1       // 0,5…2, bez zmiany tonacji
    public var pitch: Float = 0       // −12…12 półtonów
    public var speed: Float = 1       // 0,5…2, jak szybsza płyta
    public var removeVoice = false

    public init(echo: Float = 0, reverb: Float = 0, chorus: Float = 0, flanger: Float = 0, enhancer: Float = 0,
                bass: Float = 0, tempo: Float = 1, pitch: Float = 0, speed: Float = 1, removeVoice: Bool = false) {
        (self.echo, self.reverb, self.chorus, self.flanger, self.enhancer) = (echo, reverb, chorus, flanger, enhancer)
        (self.bass, self.tempo, self.pitch, self.speed, self.removeVoice) = (bass, tempo, pitch, speed, removeVoice)
    }

    public init(from decoder: any Swift.Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        read(.echo, &echo); read(.reverb, &reverb); read(.chorus, &chorus); read(.flanger, &flanger)
        read(.enhancer, &enhancer); read(.bass, &bass); read(.tempo, &tempo); read(.pitch, &pitch)
        read(.speed, &speed); read(.removeVoice, &removeVoice)
    }
}
