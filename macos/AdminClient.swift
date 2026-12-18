import Foundation
import CryptoKit

/// Ephemeral owner API. No credentials in URLs, storage, logs or redirects.
final class AdminClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    enum Failure: Error { case unauthorized, unavailable, invalid, conflict, missing, stale }
    struct Issued: Decodable {
        let key: String
        let device_id: String
        let record_id: String
    }
    let endpoint: URL
    /// 请求前缀：旧端点入口固定追加 "admin/"（端点自带路径时接在其后）；
    /// 四元组入口的路径已并入 endpoint，前缀为空。
    private let route: String
    private let session: URLSession

    /// 兼容旧入口：管理族固定 /admin（端点携带路径时追加在其后）。
    convenience init(endpoint: URL, configuration: URLSessionConfiguration = .ephemeral) {
        self.init(endpoint: endpoint, route: "admin/", configuration: configuration)
    }

    /// 四元组构造：endpoint = <scheme>://<host>:<port><path>；path 即管理族前缀
    /// （默认 /admin，尾斜杠容忍并去除，::1 自动加方括号）。
    convenience init(scheme: String, host: String, port: UInt16, path: String = "/admin",
                     configuration: URLSessionConfiguration = .ephemeral) {
        var normalized = path
        if !normalized.hasPrefix("/") { normalized = "/" + normalized }
        while normalized.count > 1 && normalized.hasSuffix("/") { normalized = String(normalized.dropLast()) }
        let authority = host == "::1" ? "[::1]" : host
        let url = URL(string: "\(scheme)://\(authority):\(port)\(normalized)")
            ?? URL(string: "\(scheme)://\(authority):\(port)")!
        self.init(endpoint: url, route: "", configuration: configuration)
    }

    private init(endpoint: URL, route: String, configuration: URLSessionConfiguration) {
        self.endpoint = endpoint
        self.route = route
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 15
        session = URLSession(configuration: configuration)
    }

    deinit { session.invalidateAndCancel() }

    /// 复制当前客户端（端点与路由前缀不变），供测试模拟另一管理端并发编辑。
    func duplicated() -> AdminClient {
        AdminClient(endpoint: endpoint, route: route, configuration: .ephemeral)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    /// 构造族内请求 URL（<endpoint><route><resource><path>），供发送与测试共用。
    func requestURL(resource: String, path: String) -> URL {
        endpoint.appendingPathComponent(route + resource + path)
    }

    private func send(_ method: String, _ path: String, token: String, name: String? = nil,
                      revision: Int64? = nil, expected: Int, resource: String = "devices") async throws -> Data {
        guard endpoint.scheme == "https" || (endpoint.scheme == "http" &&
              ["localhost", "127.0.0.1", "[::1]", "::1"].contains(endpoint.host ?? "")) else {
            throw Failure.unavailable
        }
        guard (32...128).contains(token.utf8.count), token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw Failure.unauthorized
        }
        var request = URLRequest(url: requestURL(resource: resource, path: path))
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let deviceList = method == "GET" && resource == "devices" && path.isEmpty
        if deviceList { request.setValue("1", forHTTPHeaderField: "X-NPS-Device-Network") }
        if let revision { request.setValue("\"\(revision)\"", forHTTPHeaderField: "If-Match") }
        if let name {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["name": name])
        }
        let (bytes, response) = try await session.bytes(for: request, delegate: self)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw Failure.unavailable }
        switch status {
        case expected: break
        case 401, 403: throw Failure.unauthorized
        case 400: throw Failure.invalid
        case 404: throw Failure.missing
        case 409: throw Failure.conflict
        case 412, 428: throw Failure.stale
        default: throw Failure.unavailable
        }
        var data = Data()
        let responseLimit = deviceList ? 131072 : 65536
        for try await byte in bytes {
            guard data.count < responseLimit else { throw Failure.invalid }
            data.append(byte)
        }
        return data
    }

    func list(_ token: String) async throws -> AdminSnapshot {
        let data = try await send("GET", "", token: token, expected: 200)
        return try AdminSnapshot.parse(data)
    }

    func history(_ token: String) async throws -> AdminAudit {
        let data = try await send("GET", "", token: token, expected: 200, resource: "audit")
        return try AdminAudit.parse(data)
    }

    func issue(_ token: String, name: String? = nil, replacing old: AdminSnapshot.Device? = nil) async throws -> Issued {
        let path = old.map { "/" + $0.device_id + "/rotate" } ?? ""
        let data = try await send("POST", path, token: token, name: name, revision: old?.revision, expected: 201)
        let issued = try JSONDecoder().decode(Issued.self, from: data)
        let hex = Array(issued.key.utf8)
        guard hex.count == 64, hex.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw Failure.invalid
        }
        let raw = stride(from: 0, to: hex.count, by: 2).compactMap {
            UInt8(String(decoding: hex[$0..<$0+2], as: UTF8.self), radix:16)
        }
        let id = SHA256.hash(data: Data(raw)).prefix(16).map { String(format:"%02x", $0) }.joined()
        guard issued.device_id == id, old == nil || (old?.record_id == issued.record_id && old?.device_id != id)
        else { throw Failure.invalid }
        return issued
    }

    func update(_ token: String, device: AdminSnapshot.Device, name: String) async throws {
        _ = try await send("PATCH", "/" + device.device_id, token: token, name: name, revision: device.revision, expected: 204)
    }

    func remove(_ token: String, device: AdminSnapshot.Device) async throws {
        _ = try await send("DELETE", "/" + device.device_id, token: token, revision: device.revision, expected: 204)
    }
}
