import AppleRemoteAudioCore
import AppleRemotePacketLogger
import Foundation
import Network

enum AppleRemoteAudioCaptureMain {
    private static var server: CaptureServer?
    private static var packetLoggerProbe: AppleRemotePacketLoggerClient?
    private static var voiceController: AppleRemoteVoiceController?
    private static var audioProbeParser = AppleRemoteXPCVoiceParser()
    private static var audioProbeDecoder: AppleRemoteOpusDecoder?
    private static var audioProbeStarted = false
    private static var audioProbePackets = 0
    private static var audioProbeFrames = 0
    private static var audioProbeSamples = 0
    private static var audioProbePeak = 0
    private static var audioProbeRecordTypes = [Int](repeating: 0, count: 256)

    static func main() {
        let args = CommandLine.arguments
        if args.contains("--packetlogger-probe") {
            runPacketLoggerProbe()
            dispatchMain()
        }
        if args.contains("--voice-command-probe") {
            runVoiceCommandProbe()
        }
        if let probeIndex = args.firstIndex(of: "--packetlogger-audio-probe") {
            let duration = probeIndex + 1 < args.count ? Double(args[probeIndex + 1]) ?? 8 : 8
            runPacketLoggerAudioProbe(duration: max(2, min(duration, 30)))
            dispatchMain()
        }
        guard let portIndex = args.firstIndex(of: "--port"), portIndex + 1 < args.count,
              let port = UInt16(args[portIndex + 1])
        else {
            fputs("usage: SayAllAppleRemoteAudioCapture --port 0 [--token-stdin | --token TOKEN]\n", stderr)
            exit(2)
        }
        let token: String
        if args.contains("--token-stdin") {
            guard let stdinToken = readTokenFromStdin(), !stdinToken.isEmpty else {
                fputs("missing auth token on stdin\n", stderr)
                exit(2)
            }
            token = stdinToken
        } else if let tokenIndex = args.firstIndex(of: "--token"), tokenIndex + 1 < args.count {
            token = String(args[tokenIndex + 1])
        } else {
            fputs("usage: SayAllAppleRemoteAudioCapture --port 0 [--token-stdin | --token TOKEN]\n", stderr)
            exit(2)
        }
        let captureServer = CaptureServer(requestedPort: port, token: token)
        server = captureServer
        captureServer.start()
        dispatchMain()
    }

    private static func readTokenFromStdin() -> String? {
        var collected = Data()
        while collected.count < 4096 {
            let chunk = FileHandle.standardInput.availableData
            if chunk.isEmpty { break }
            collected.append(chunk)
            if collected.contains(0x0A) { break }
        }
        if let newline = collected.firstIndex(of: 0x0A) {
            collected = Data(collected.prefix(upTo: newline))
        }
        return String(data: collected, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func finishProbe(exitCode: Int32) -> Never {
        packetLoggerProbe?.stopSynchronously()
        packetLoggerProbe = nil
        exit(exitCode)
    }

    private static func runPacketLoggerProbe() {
        let stateQueue = DispatchQueue(label: "SayAll.appleRemoteAudio.packetLoggerProbe")
        let client = AppleRemotePacketLoggerClient(
            stateQueue: stateQueue,
            callbackQueue: .main,
            onPacket: { _ in
                FileHandle.standardOutput.write(Data("PROBE_RESULT packet_received_without_prompt\n".utf8))
                finishProbe(exitCode: 0)
            },
            onEvent: { event in
                switch event {
                case .connecting:
                    FileHandle.standardOutput.write(Data("PROBE_STATE connecting\n".utf8))
                case .requiresAuthorization:
                    FileHandle.standardOutput.write(Data("PROBE_RESULT requires_authorization\n".utf8))
                    finishProbe(exitCode: 0)
                case .authorized:
                    FileHandle.standardOutput.write(Data("PROBE_RESULT authorized_without_prompt\n".utf8))
                    finishProbe(exitCode: 0)
                case .profileRequired:
                    FileHandle.standardOutput.write(Data("PROBE_RESULT profile_required\n".utf8))
                    finishProbe(exitCode: 3)
                case .authorizing:
                    FileHandle.standardOutput.write(Data("PROBE_RESULT unexpected_authorizing\n".utf8))
                    finishProbe(exitCode: 4)
                case .stopped:
                    FileHandle.standardOutput.write(Data("PROBE_RESULT stopped\n".utf8))
                    finishProbe(exitCode: 5)
                case .failed(let failure):
                    FileHandle.standardOutput.write(
                        Data("PROBE_RESULT failed reason=\(failure.diagnosticCode)\n".utf8)
                    )
                    finishProbe(exitCode: 6)
                }
            }
        )
        packetLoggerProbe = client
        client.start()
    }

    private static func runVoiceCommandProbe() {
        guard let controller = AppleRemoteVoiceController() else {
            print("VOICE_COMMAND_PROBE failed reason=hid_manager_open_failed")
            exit(20)
        }
        let start = controller.setActive(true)
        usleep(100_000)
        let stop = controller.setActive(false)
        print("VOICE_COMMAND_PROBE start=\(start) stop=\(stop)")
        exit(start == .accepted && stop == .accepted ? 0 : 21)
    }

    private static func runPacketLoggerAudioProbe(duration: TimeInterval) {
        let stateQueue = DispatchQueue(label: "SayAll.appleRemoteAudio.packetLoggerAudioProbe")
        audioProbeParser = AppleRemoteXPCVoiceParser()
        audioProbeDecoder = AppleRemoteOpusDecoder(sampleRate: 16_000)
        audioProbeStarted = false
        audioProbePackets = 0
        audioProbeFrames = 0
        audioProbeSamples = 0
        audioProbePeak = 0
        audioProbeRecordTypes = [Int](repeating: 0, count: 256)
        guard audioProbeDecoder != nil else {
            FileHandle.standardOutput.write(Data("AUDIO_PROBE_RESULT failed reason=opus_decoder_missing\n".utf8))
            exit(10)
        }

        let client = AppleRemotePacketLoggerClient(
            stateQueue: stateQueue,
            callbackQueue: stateQueue,
            allowsPacketAsAuthorization: true,
            onPacket: { packet in
                audioProbePackets += 1
                if AppleRemotePacketLoggerRecord.isValid(packet) {
                    let typeIndex = packet.index(packet.startIndex, offsetBy: 12)
                    audioProbeRecordTypes[Int(packet[typeIndex])] += 1
                }
                for opusPacket in audioProbeParser.ingestXPCPacket(packet) {
                    audioProbeFrames += 1
                    guard let samples = audioProbeDecoder?.decode(opusPacket) else { continue }
                    audioProbeSamples += samples.count
                    for sample in samples {
                        audioProbePeak = max(audioProbePeak, abs(Int(sample)))
                    }
                }
            },
            onEvent: { event in
                switch event {
                case .connecting:
                    FileHandle.standardOutput.write(Data("AUDIO_PROBE_STATE connecting\n".utf8))
                case .requiresAuthorization:
                    FileHandle.standardOutput.write(Data("AUDIO_PROBE_STATE authorization_required\n".utf8))
                    packetLoggerProbe?.requestAuthorization()
                case .authorizing:
                    FileHandle.standardOutput.write(Data("AUDIO_PROBE_STATE authorizing\n".utf8))
                case .authorized:
                    guard !audioProbeStarted else { return }
                    audioProbeStarted = true
                    let controller = AppleRemoteVoiceController()
                    voiceController = controller
                    guard let controller else {
                        FileHandle.standardOutput.write(Data("AUDIO_PROBE_RESULT failed reason=hid_manager_open_failed\n".utf8))
                        finishProbe(exitCode: 11)
                    }
                    let startResult = controller.setActive(true)
                    guard startResult == .accepted else {
                        FileHandle.standardOutput.write(Data("AUDIO_PROBE_RESULT failed reason=voice_start_\(startResult)\n".utf8))
                        finishProbe(exitCode: 12)
                    }
                    FileHandle.standardOutput.write(
                        Data("AUDIO_PROBE_STATE recording duration_seconds=\(Int(duration))\n".utf8)
                    )
                    stateQueue.asyncAfter(deadline: .now() + duration) {
                        let stopResult = voiceController?.setActive(false)
                        let typeSummary = audioProbeRecordTypes.enumerated()
                            .filter { $0.element > 0 }
                            .map { String(format: "%02X:%d", $0.offset, $0.element) }
                            .joined(separator: ",")
                        let summary = "AUDIO_PROBE_RESULT completed "
                            + "packets=\(audioProbePackets) "
                            + "frames=\(audioProbeFrames) "
                            + "samples=\(audioProbeSamples) "
                            + "peak=\(audioProbePeak) "
                            + "xpc_blobs=\(audioProbeParser.statistics.xpcBlobsSeen) "
                            + "raw_acl=\(audioProbeParser.statistics.normalizedRawACLPackets) "
                            + "records=\(audioProbeParser.statistics.packetLoggerRecordsSeen) "
                            + "inbound_acl=\(audioProbeParser.statistics.inboundACLPacketsSeen) "
                            + "att_values=\(audioProbeParser.statistics.completedATTValues) "
                            + "voice_wrappers=\(audioProbeParser.statistics.validVoiceWrappers) "
                            + "streams_locked=\(audioProbeParser.statistics.streamsLocked) "
                            + "record_types=\(typeSummary.isEmpty ? "none" : typeSummary) "
                            + "stop=\(String(describing: stopResult))\n"
                        FileHandle.standardOutput.write(Data(summary.utf8))
                        finishProbe(exitCode: audioProbeFrames > 0 && audioProbeSamples > 0 && audioProbePeak > 0 ? 0 : 13)
                    }
                case .profileRequired:
                    FileHandle.standardOutput.write(Data("AUDIO_PROBE_RESULT failed reason=profile_required\n".utf8))
                    finishProbe(exitCode: 14)
                case .failed(let failure):
                    FileHandle.standardOutput.write(
                        Data("AUDIO_PROBE_RESULT failed reason=\(failure.diagnosticCode)\n".utf8)
                    )
                    finishProbe(exitCode: 15)
                case .stopped:
                    break
                }
            }
        )
        packetLoggerProbe = client
        client.start()
    }
}

AppleRemoteAudioCaptureMain.main()

private final class CaptureServer {
    private static let maximumCommandBufferBytes = 64 * 1024
    private static let maximumPendingConnections = 8

    private let requestedPort: UInt16
    private let tokenData: Data
    private let queue = DispatchQueue(label: "SayAll.appleRemoteAudio.capture")
    private var listener: NWListener?
    private var connection: NWConnection?
    private var pendingConnections: [ObjectIdentifier: NWConnection] = [:]
    private var commandBuffer = Data()
    private var voiceController: AppleRemoteVoiceController?
    private var capturing = false
    private var authorized = false
    private let packetStreamReady = true
    private let packetStreamStatus = "ready"

    init(requestedPort: UInt16, token: String) {
        self.requestedPort = requestedPort
        self.tokenData = Data(token.utf8)
    }

    func start() {
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(
                host: .ipv4(.loopback),
                port: NWEndpoint.Port(rawValue: requestedPort) ?? .any
            )
            let listener = try NWListener(using: params)
            listener.stateUpdateHandler = { state in
                if case .ready = state, let port = listener.port {
                    let line = Data("READY \(port.rawValue)\n".utf8)
                    FileHandle.standardOutput.write(line)
                    try? FileHandle.standardOutput.synchronize()
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            fputs("listener failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private func accept(_ candidate: NWConnection) {
        guard pendingConnections.count < Self.maximumPendingConnections else {
            candidate.cancel()
            return
        }
        let candidateID = ObjectIdentifier(candidate)
        pendingConnections[candidateID] = candidate
        candidate.stateUpdateHandler = { [weak self, weak candidate] state in
            guard let self, let candidate else { return }
            switch state {
            case .failed, .cancelled:
                self.pendingConnections.removeValue(forKey: ObjectIdentifier(candidate))
                if self.connection === candidate {
                    self.stopCapture()
                    self.connection = nil
                    self.authorized = false
                    self.commandBuffer.removeAll(keepingCapacity: false)
                }
            default:
                break
            }
        }
        candidate.start(queue: queue)
        receiveUnauthenticated(candidate, buffer: Data())
    }

    private func receiveUnauthenticated(_ candidate: NWConnection, buffer: Data) {
        candidate.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self, weak candidate] data, _, isComplete, error in
            guard let self, let candidate else { return }
            let candidateID = ObjectIdentifier(candidate)
            guard self.pendingConnections[candidateID] != nil else { return }
            var pending = buffer
            if let data, !data.isEmpty {
                guard pending.count + data.count <= Self.maximumCommandBufferBytes else {
                    self.pendingConnections.removeValue(forKey: candidateID)
                    self.sendStatus("unauthorized", on: candidate)
                    candidate.cancel()
                    return
                }
                pending.append(data)
                let frames = AppleRemoteAudioIPC.decodeFrames(buffer: &pending)
                if let first = frames.first {
                    self.pendingConnections.removeValue(forKey: candidateID)
                    guard first.kind == .hello,
                          Self.constantTimeEqual(first.payload, self.tokenData) else {
                        self.sendStatus("unauthorized", on: candidate)
                        candidate.cancel()
                        return
                    }
                    if self.connection !== candidate {
                        self.stopCapture()
                        self.connection?.cancel()
                    }
                    self.connection = candidate
                    self.authorized = true
                    self.commandBuffer = pending
                    self.sendStatus(self.packetStreamStatus, on: candidate)
                    for extra in frames.dropFirst() {
                        self.handle(extra, on: candidate)
                    }
                    if isComplete || error != nil {
                        self.stopCapture()
                        self.connection = nil
                        self.authorized = false
                        self.commandBuffer.removeAll(keepingCapacity: false)
                    } else {
                        self.receive(on: candidate)
                    }
                    return
                }
            }
            if isComplete || error != nil {
                self.pendingConnections.removeValue(forKey: candidateID)
                candidate.cancel()
            } else {
                self.receiveUnauthenticated(candidate, buffer: pending)
            }
        }
    }

    private func receive(on activeConnection: NWConnection) {
        activeConnection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak activeConnection] data, _, isComplete, error in
            guard let self, let activeConnection, self.connection === activeConnection else { return }
            if let data, !data.isEmpty {
                guard self.commandBuffer.count + data.count <= Self.maximumCommandBufferBytes else {
                    self.stopCapture()
                    self.commandBuffer.removeAll(keepingCapacity: false)
                    activeConnection.cancel()
                    self.connection = nil
                    self.authorized = false
                    return
                }
                self.commandBuffer.append(data)
                for frame in AppleRemoteAudioIPC.decodeFrames(buffer: &self.commandBuffer) {
                    self.handle(frame, on: activeConnection)
                }
            }
            if isComplete || error != nil {
                if self.connection === activeConnection {
                    self.stopCapture()
                    self.connection = nil
                    self.authorized = false
                    self.commandBuffer.removeAll(keepingCapacity: false)
                }
            } else {
                self.receive(on: activeConnection)
            }
        }
    }

    private func handle(_ frame: AppleRemoteAudioIPC.Frame, on activeConnection: NWConnection) {
        guard self.connection === activeConnection else { return }
        switch frame.kind {
        case .hello:
            guard Self.constantTimeEqual(frame.payload, tokenData) else {
                sendStatus("unauthorized", on: activeConnection)
                activeConnection.cancel()
                return
            }
            authorized = true
            sendStatus(packetStreamStatus, on: activeConnection)
        case .start:
            guard authorized else { sendStatus("unauthorized", on: activeConnection); return }
            startCapture()
        case .stop:
            guard authorized else { sendStatus("unauthorized", on: activeConnection); return }
            stopCapture()
        case .status, .pcm:
            break
        }
    }

    private func sendStatus(_ status: String, on target: NWConnection) {
        let frame = AppleRemoteAudioIPC.Frame(kind: .status, payload: Data(status.utf8))
        target.send(content: AppleRemoteAudioIPC.encode(frame), completion: .contentProcessed { _ in })
    }

    private static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= a ^ b
        }
        return diff == 0
    }

    private func startCapture() {
        guard !capturing else { return }
        guard packetStreamReady else {
            sendStatus(packetStreamStatus)
            return
        }
        guard let controller = AppleRemoteVoiceController() else {
            sendStatus("unavailable:remote_microphone_control")
            return
        }
        voiceController = controller
        capturing = true
        guard controller.setActive(true) == .accepted else {
            finishCapture(status: "unavailable:remote_microphone_start_failed")
            return
        }
        sendStatus("capturing")
    }

    private func stopCapture() {
        finishCapture(status: "stopped")
    }

    private func finishCapture(status: String) {
        guard capturing || voiceController != nil else { return }
        _ = voiceController?.setActive(false)
        capturing = false
        voiceController = nil
        sendStatus(status)
    }

    private func sendStatus(_ status: String) {
        connection?.send(
            content: AppleRemoteAudioIPC.encode(.init(kind: .status, payload: Data(status.utf8))),
            completion: .contentProcessed { _ in }
        )
    }

}
