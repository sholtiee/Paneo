import Foundation

@objc(PaneoSceneEndpoint)
protocol SceneEndpoint {
    @objc(load:parameters:seed:reply:)
    func load(_ source: Data, parameters: Data, seed: UInt32, reply: @escaping (String?) -> Void)
    @objc(frame:width:height:x:y:active:reply:)
    func frame(_ time: Double, width: Double, height: Double, x: Double, y: Double, active: Bool,
               reply: @escaping (Data?, String?) -> Void)
}

/// A preview and a running wallpaper never share an interpreter or uncommitted settings.
@MainActor
final class SceneSession {
    private let connection = NSXPCConnection(serviceName: "io.github.sholtiee.Paneo.Scene")
    private var failure: String?
    private var pending: ((Result<Data, Error>) -> Void)?
    private var generation = 0
    private var loading = true
    private var queued: (() -> Void)?

    init(source: String, parameters: Data, seed: UInt32 = 1) {
        connection.remoteObjectInterface = NSXPCInterface(with: SceneEndpoint.self)
        connection.interruptionHandler = { [weak self] in
            DispatchQueue.main.async { self?.fail(nil) }
        }
        connection.invalidationHandler = { [weak self] in
            DispatchQueue.main.async { self?.fail(nil) }
        }
        connection.resume()
        let bytes = Data(source.utf8)
        guard bytes.count <= 524288, parameters.count <= 65536,
              !bytes.contains(0), !parameters.contains(0), let proxy else { fail(nil); return }
        proxy.load(bytes, parameters: parameters, seed: seed) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.failure == nil else { return }
                self.loading = false
                if let error { self.fail(error); return }
                let first = self.queued
                self.queued = nil
                first?()
            }
        }
    }

    private var proxy: SceneEndpoint? {
        connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            DispatchQueue.main.async { self?.fail(error.localizedDescription) }
        } as? SceneEndpoint
    }

    func frame(time: Double, size: CGSize, cursor: CGPoint?, completion: @escaping (Result<Data, Error>) -> Void) {
        if let failure { completion(.failure(problem(failure))); return }
        guard pending == nil else { completion(.failure(problem(paneText("Frame already pending", "Кадр ещё не готов")))); return }
        pending = completion
        generation &+= 1
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + (loading ? 5 : 1)) { [weak self] in
            if let self, self.generation == current, self.pending != nil { self.fail(nil) }
        }
        let request: () -> Void = { [weak self] in
            guard let self, let service = self.proxy else { self?.fail(nil); return }
            service.frame(time, width: size.width, height: size.height, x: Double(cursor?.x ?? 0), y: Double(cursor?.y ?? 0),
                          active: cursor != nil) { [weak self] data, error in
                DispatchQueue.main.async {
                    guard let self, self.generation == current else { return }
                    guard let data, data.count <= 524288 else { self.fail(error); return }
                    let callback = self.pending
                    self.pending = nil
                    callback?(.success(data))
                }
            }
        }
        if loading { queued = request } else { request() }
    }

    private func problem(_ message: String) -> NSError {
        NSError(domain: "Paneo.Scene", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func fail(_ detail: String?) {
        guard failure == nil else { return }
        let message = detail ?? paneText("Scene service stopped or timed out.", "Сервис сцены остановлен или не ответил вовремя.")
        failure = message
        let callback = pending
        stop()
        callback?(.failure(problem(message)))
    }

    func stop() {
        generation &+= 1
        pending = nil
        queued = nil
        connection.invalidate()
    }

    deinit { connection.invalidate() }
}
