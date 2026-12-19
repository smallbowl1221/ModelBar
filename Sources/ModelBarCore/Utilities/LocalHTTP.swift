import Foundation

public enum ProviderError: LocalizedError, Sendable, Equatable {
    case unavailable
    case invalidResponse
    case http(Int)
    case network(Int)
    case busy
    case unknownActivity
    case unsupported
    case noLongerLoaded
    case notVerified
    case neverExited
    case system(Int32)

    public var errorDescription: String? { String(describing: self) }
}

public protocol LocalHTTP: Sendable {
    func request(_ endpoint: LocalEndpoint, path: String, token: String?, body: Data?) async throws -> Data
}

private final class BlockRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct LoopbackHTTP: LocalHTTP {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: BlockRedirect(), delegateQueue: nil)
    }

    public func request(_ endpoint: LocalEndpoint, path: String, token: String?, body: Data?) async throws -> Data {
        var request = URLRequest(url: endpoint.url(path: path), cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: body == nil ? 2 : 3)
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let response = response as? HTTPURLResponse else { throw ProviderError.invalidResponse }
            guard (200..<300).contains(response.statusCode) else { throw ProviderError.http(response.statusCode) }
            // ComfyUI queues may contain complete workflows. Minimize retention and bound response sizes.
            let limit = 4 * 1024 * 1024
            guard response.expectedContentLength <= limit else { throw ProviderError.invalidResponse }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { throw ProviderError.invalidResponse }
                data.append(byte)
            }
            return data
        } catch let error as ProviderError {
            throw error
        } catch let error as URLError {
            if [.cannotConnectToHost, .cannotFindHost, .notConnectedToInternet].contains(error.code) {
                throw ProviderError.unavailable
            }
            throw ProviderError.network(error.code.rawValue)
        }
    }
}

extension LocalHTTP {
    func json<T: Decodable>(_ type: T.Type, at endpoint: LocalEndpoint, path: String,
                            token: String? = nil, body: Data? = nil) async throws -> T {
        let data = try await request(endpoint, path: path, token: token, body: body)
        guard let value = try? JSONDecoder().decode(type, from: data) else {
            throw ProviderError.invalidResponse
        }
        return value
    }

}
