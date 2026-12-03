import AppleRemoteHCIProtocol
import Foundation
import Security

final class AppleRemoteHCIConfigurationClient {
    enum Result: Equatable {
        case ready
        case failed(String)
    }

    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var prepared = false

    deinit {
        stop()
    }

    func prepare(completion: @escaping (Result) -> Void) {
        lock.lock()
        if connection != nil {
            let wasPrepared = prepared
            lock.unlock()
            completion(.failed(
                wasPrepared
                    ? "configuration_already_prepared"
                    : "configuration_in_progress"
            ))
            return
        }
        let connection = NSXPCConnection(
            machServiceName: AppleRemoteHCIConstants.machServiceName,
            options: .privileged
        )
        self.connection = connection
        self.prepared = false
        lock.unlock()

        AppLogger.shared.write(
            "APPLE REMOTE HCI XPC phase=connecting service=present " +
                Self.clientSignatureDiagnostic()
        )
        connection.remoteObjectInterface = NSXPCInterface(
            with: AppleRemoteHCIServiceProtocol.self
        )
        connection.invalidationHandler = { [weak self, weak connection] in
            AppLogger.shared.write("APPLE REMOTE HCI XPC phase=invalidated")
            guard let self else { return }
            self.lock.lock()
            if self.connection === connection {
                self.connection = nil
                self.prepared = false
            }
            self.lock.unlock()
        }
        connection.interruptionHandler = { [weak self, weak connection] in
            AppLogger.shared.write("APPLE REMOTE HCI XPC phase=interrupted")
            guard let self else { return }
            self.lock.lock()
            let shouldInvalidate = self.connection === connection
            if shouldInvalidate {
                self.connection = nil
                self.prepared = false
            }
            self.lock.unlock()
            if shouldInvalidate {
                connection?.invalidate()
            }
        }
        connection.resume()

        let latch = CompletionLatch()
        let remote = connection.remoteObjectProxyWithErrorHandler { error in
            guard latch.claim() else { return }
            AppLogger.shared.write(
                "APPLE REMOTE HCI XPC phase=failed result=remote_proxy_error " +
                    AppLogger.errorFields(error)
            )
            completion(.failed(
                "hci_helper_unreachable_\((error as NSError).code)"
            ))
        }
        guard let helper = remote as? AppleRemoteHCIServiceProtocol else {
            if latch.claim() {
                completion(.failed("hci_helper_interface_unavailable"))
            }
            return
        }
        helper.prepareConfiguration { [weak self, weak connection] succeeded, status in
            guard latch.claim() else { return }
            if let self {
                self.lock.lock()
                if self.connection === connection {
                    self.prepared = succeeded
                }
                self.lock.unlock()
            }
            completion(succeeded ? .ready : .failed(status))
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 8) {
            guard latch.claim() else { return }
            completion(.failed("hci_helper_timed_out"))
        }
    }

    private static func clientSignatureDiagnostic() -> String {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(
            Bundle.main.bundleURL as CFURL,
            [],
            &staticCode
        ) == errSecSuccess, let staticCode else {
            return "client_signature=unavailable"
        }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &information
        ) == errSecSuccess,
        let values = information as? [String: Any]
        else {
            return "client_signature=unavailable"
        }
        let identifier = values[kSecCodeInfoIdentifier as String] as? String
        let teamIdentifier = values[kSecCodeInfoTeamIdentifier as String] as? String
        let isAdHoc = teamIdentifier == nil
        return "client_identifier_matches=\(identifier == AppleRemoteHCIConstants.expectedClientIdentifier) " +
            "client_team_matches=\(teamIdentifier == AppleRemoteHCIConstants.expectedTeamIdentifier) " +
            "client_signature_adhoc=\(isAdHoc)"
    }

    func stop() {
        lock.lock()
        let activeConnection = connection
        let wasPrepared = prepared
        connection = nil
        prepared = false
        lock.unlock()

        guard let activeConnection else { return }
        guard wasPrepared else {
            activeConnection.invalidate()
            return
        }
        let latch = CompletionLatch()
        let finishInvalidation: () -> Void = {
            guard latch.claim() else { return }
            activeConnection.invalidate()
        }
        if let helper = activeConnection.remoteObjectProxyWithErrorHandler({ _ in
            finishInvalidation()
        }) as? AppleRemoteHCIServiceProtocol {
            helper.releaseConfiguration { _, _ in
                finishInvalidation()
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
                finishInvalidation()
            }
        } else {
            finishInvalidation()
        }
    }

    func sealAuthorizationRight(completion: @escaping (Bool) -> Void) {
        lock.lock()
        let activeConnection = connection
        lock.unlock()
        guard let activeConnection else {
            completion(false)
            return
        }
        let latch = CompletionLatch()
        let remote = activeConnection.remoteObjectProxyWithErrorHandler { _ in
            guard latch.claim() else { return }
            completion(false)
        }
        guard let helper = remote as? AppleRemoteHCIServiceProtocol else {
            completion(false)
            return
        }
        helper.sealAuthorizationRight { succeeded, _ in
            guard latch.claim() else { return }
            completion(succeeded)
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 8) {
            guard latch.claim() else { return }
            completion(false)
        }
    }

    private final class CompletionLatch: @unchecked Sendable {
        private let lock = NSLock()
        private var completed = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !completed else { return false }
            completed = true
            return true
        }
    }
}
