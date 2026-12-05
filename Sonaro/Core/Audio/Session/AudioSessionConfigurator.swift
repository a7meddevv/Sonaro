import AVFAudio

/// What the hardware is actually delivering — shown to the user, never marketing numbers.
struct InputDescription: Equatable, Sendable {
    var portName: String
    var portType: String
    var dataSourceName: String?
    var isStereoPattern: Bool
    var sessionSampleRate: Double
    var sessionInputChannels: Int
}

enum AudioSessionConfigurator {
    /// Configures and activates the session for capture.
    /// - No preferred sample rate is set: the input's native rate is used (no resampling).
    /// - `.allowBluetooth` is deliberately absent, so a lower-quality HFP headset mic is never chosen automatically.
    static func activateForRecording(mode: RecordingMode) throws -> InputDescription {
        let session = AVAudioSession.sharedInstance()
        let sessionMode: AVAudioSession.Mode = mode == .studioPure ? .measurement : .default
        try session.setCategory(.record, mode: sessionMode, options: [])
        try session.setActive(true)

        if session.currentRoute.inputs.first?.portType == .builtInMic {
            preferBuiltInStereo(session)
        } else {
            // External interfaces: capture every channel they offer.
            let maxChannels = session.maximumInputNumberOfChannels
            if maxChannels > 1 { try? session.setPreferredInputNumberOfChannels(maxChannels) }
        }
        return describe(session)
    }

    static func activateForPlayback() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setActive(true)
    }

    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func describe(_ session: AVAudioSession = .sharedInstance()) -> InputDescription {
        let input = session.currentRoute.inputs.first
        let source = session.inputDataSource
        return InputDescription(portName: input?.portName ?? String(localized: "No input"),
                                portType: input?.portType.rawValue ?? "",
                                dataSourceName: source?.dataSourceName,
                                isStereoPattern: source?.selectedPolarPattern == .stereo,
                                sessionSampleRate: session.sampleRate,
                                sessionInputChannels: session.inputNumberOfChannels)
    }

    /// Real stereo from the built-in microphones, when a data source supports the stereo polar pattern.
    private static func preferBuiltInStereo(_ session: AVAudioSession) {
        guard let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }),
              let source = builtIn.dataSources?.first(where: { $0.supportedPolarPatterns?.contains(.stereo) == true })
        else { return }
        do {
            try source.setPreferredPolarPattern(.stereo)
            try builtIn.setPreferredDataSource(source)
            try session.setPreferredInput(builtIn)
            // Keeps left/right correct when the phone is held upright.
            try session.setPreferredInputOrientation(.portrait)
        } catch {
            // Stereo is an enhancement; mono capture remains valid. The UI reports the real channel count.
        }
    }
}
