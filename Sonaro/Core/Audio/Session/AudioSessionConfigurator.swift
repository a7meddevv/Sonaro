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

        #if os(iOS)
        if session.currentRoute.inputs.first?.portType == .builtInMic {
            preferBuiltInStereo(session)
        } else {
            // External interfaces: capture every channel they offer.
            let maxChannels = session.maximumInputNumberOfChannels
            if maxChannels > 1 { try? session.setPreferredInputNumberOfChannels(maxChannels) }
        }
        #endif
        // watchOS: the watch's built-in microphone as the system delivers it (no input choice there).
        return describe(session)
    }

    static func activateForPlayback() throws {
        let session = AVAudioSession.sharedInstance()
        #if os(watchOS)
        // watchOS plays recordings through Bluetooth headphones or the speaker the person picks; the
        // session is activated by `activateForWatchPlayback()` (route picker) before playing.
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        #else
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setActive(true)
        #endif
    }

    #if os(watchOS)
    /// Shows the system's audio route picker when needed and activates playback. False when the person
    /// dismissed it or no output is available.
    static func activateForWatchPlayback() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            return try await session.activate(options: [])
        } catch {
            return false
        }
    }
    #endif

    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func describe(_ session: AVAudioSession = .sharedInstance()) -> InputDescription {
        let input = session.currentRoute.inputs.first
        #if os(watchOS)
        // Data sources and polar patterns are not part of watchOS: the port and the session rate only.
        // The real channel count of a watch recording comes from the engine's input format.
        return InputDescription(portName: input?.portName ?? String(localized: "No input"),
                                portType: input?.portType.rawValue ?? "",
                                dataSourceName: nil,
                                isStereoPattern: false,
                                sessionSampleRate: session.sampleRate,
                                sessionInputChannels: 0)
        #else
        let source = session.inputDataSource
        return InputDescription(portName: input?.portName ?? String(localized: "No input"),
                                portType: input?.portType.rawValue ?? "",
                                dataSourceName: source?.dataSourceName,
                                isStereoPattern: source?.selectedPolarPattern == .stereo,
                                sessionSampleRate: session.sampleRate,
                                sessionInputChannels: session.inputNumberOfChannels)
        #endif
    }

    #if os(iOS)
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
    #endif
}
