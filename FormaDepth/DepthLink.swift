import Foundation
import CryptoKit
import Security

struct Pairing: Decodable {
    let forma: Int
    let ip: String
    let port: Int
    let token: String
    let pin: String

    static func parse(_ text: String) -> Pairing? {
        guard let code = try? JSONDecoder().decode(Pairing.self, from: Data(text.utf8)),
              code.forma == 1, (1...65535).contains(code.port),
              code.token.count == 48, code.token.allSatisfy({ $0.isHexDigit }),
              code.pin.count == 64, code.pin.allSatisfy({ $0.isHexDigit }) else { return nil }
        let octets = code.ip.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard octets.count == 4, octets.map({ String($0) }).joined(separator: ".") == code.ip,
              octets[0] == 10 || (octets[0] == 192 && octets[1] == 168) ||
              (octets[0] == 172 && (16...31).contains(octets[1])) else { return nil }
        return code
    }
}

private final class PinnedServer: NSObject, URLSessionTaskDelegate {
    let pin: String
    init(_ pin: String) { self.pin = pin }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let cert = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let digest = SHA256.hash(data: SecCertificateCopyData(cert) as Data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        guard hex == pin else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// The UI owns this link. The desktop grants a single frame of credit, so a
// paused viewer never builds a queue of stale camera data.
@MainActor
final class DepthLink {
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var ready = false
    var status: ((String) -> Void)?

    func connect(_ pairing: Pairing) {
        disconnect()
        guard let url = URL(string: "wss://\(pairing.ip):\(pairing.port)/iphone-depth") else { return }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(pairing.token, forHTTPHeaderField: "X-Forma-Token")
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        let client = URLSession(configuration: config, delegate: PinnedServer(pairing.pin), delegateQueue: .main)
        let task = client.webSocketTask(with: request)
        task.maximumMessageSize = 32
        session = client
        socket = task
        status?("Connecting to \(pairing.ip)…")
        task.resume()
        Task { [weak self] in
            do {
                while true {
                    let message = try await task.receive()
                    guard let self, self.socket === task else { return }
                    guard case .string("next") = message else { self.failed(task); return }
                    self.ready = true
                    self.status?("Paired · \(pairing.ip)")
                }
            } catch { self?.failed(task) }
        }
    }

    func offer(_ data: Data) {
        guard ready, let task = socket else { return }
        ready = false
        Task { [weak self] in
            do { try await task.send(.data(data)) }
            catch { self?.failed(task) }
        }
    }

    private func failed(_ task: URLSessionWebSocketTask) {
        guard task === socket else { return }
        disconnect()
        status?("Disconnected. Check Wi-Fi and local network access, then pair again.")
    }

    func disconnect() {
        ready = false
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
    }
}
