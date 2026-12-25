import AVFoundation

/// `FXProcessor` opakowany w jednostkę audio, żeby wpiąć go w AVAudioEngine.
final class FXUnit: AUAudioUnit {
    static let id = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0x6F64_6678,  // "odfx"
                                              componentManufacturer: 0x4F64_7477, componentFlags: 0, componentFlagsMask: 0)
    static let register: Void = AUAudioUnit.registerSubclass(FXUnit.self, as: id, name: "Reverbird: efekty", version: 1)

    let processor = FXProcessor(sampleRate: 48000)
    private var input, output: AUAudioUnitBus!
    private var inputs, outputs: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        input = try AUAudioUnitBus(format: format)
        output = try AUAudioUnitBus(format: format)
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [input])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [output])
        maximumFramesToRender = 4096
    }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    override var canProcessInPlace: Bool { true }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        processor.rate = Float(output.format.sampleRate)
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let processor = processor
        return { _, timestamp, frames, _, data, _, pull in
            guard let pull else { return kAudioUnitErr_NoConnection }
            var flags = AudioUnitRenderActionFlags()
            let status = pull(&flags, timestamp, frames, 0, data)
            guard status == noErr else { return status }
            let buffers = UnsafeMutableAudioBufferListPointer(data)
            if buffers.count == 2, let left = buffers[0].mData, let right = buffers[1].mData {
                processor.process(left.assumingMemoryBound(to: Float.self), right.assumingMemoryBound(to: Float.self),
                                  count: Int(frames))
            }
            return noErr
        }
    }
}
