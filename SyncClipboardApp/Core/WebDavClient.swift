import Foundation

enum WebDavError: LocalizedError {
    case invalidURL
    case unauthorized
    case httpStatus(Int, String)
    case emptyData
    case hashMismatch(expected: String, actual: String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "WebDAV 地址格式无效"
        case .unauthorized:
            return "WebDAV 认证失败 (401)，请检查用户名或应用密码"
        case .httpStatus(let code, let msg):
            return "HTTP \(code): \(msg)"
        case .emptyData:
            return "服务器返回空数据"
        case .hashMismatch(let expected, let actual):
            return "哈希校验不匹配 (期望 \(expected.prefix(8))..., 实际 \(actual.prefix(8))...)"
        }
    }
}

final class InsecureSessionDelegate: NSObject, URLSessionDelegate {
    let allowInsecure: Bool

    init(allowInsecure: Bool) {
        self.allowInsecure = allowInsecure
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowInsecure,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

final class WebDavClient {
    private let baseURL: String
    private let authHeader: String?
    private let session: URLSession
    private var fileFolderEnsured = false

    init(config: SyncConfig) {
        self.baseURL = config.normalizedBaseURL
        if !config.username.isEmpty || !config.password.isEmpty {
            let raw = "\(config.username):\(config.password)"
            let b64 = Data(raw.utf8).base64EncodedString()
            self.authHeader = "Basic \(b64)"
        } else {
            self.authHeader = nil
        }

        let sessionCfg = URLSessionConfiguration.ephemeral
        sessionCfg.timeoutIntervalForRequest = 20
        sessionCfg.timeoutIntervalForResource = 90
        sessionCfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        sessionCfg.urlCache = nil

        let delegate = InsecureSessionDelegate(allowInsecure: config.allowInsecureSSL)
        self.session = URLSession(configuration: sessionCfg, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    private func buildURL(segments: [String]) throws -> URL {
        guard !baseURL.isEmpty else { throw WebDavError.invalidURL }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/\\?#"))
        let encodedPath = segments.map { seg in
            seg.addingPercentEncoding(withAllowedCharacters: allowed) ?? seg
        }.joined(separator: "/")

        let full = encodedPath.isEmpty ? (baseURL + "/") : "\(baseURL)/\(encodedPath)"
        guard let url = URL(string: full) else { throw WebDavError.invalidURL }
        return url
    }

    private func makeRequest(url: URL, method: String, contentType: String? = nil) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        req.setValue("no-cache", forHTTPHeaderField: "Pragma")
        req.setValue("SyncClipboardTS-iOS/1.0", forHTTPHeaderField: "User-Agent")
        if let authHeader = authHeader {
            req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        }
        if let contentType = contentType {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    /// 连通性测试并自动初始化远端根目录与 file 子目录
    func testAndInitializeDirectories() async throws -> String {
        let rootURL = try buildURL(segments: [])
        var propReq = makeRequest(url: rootURL, method: "PROPFIND")
        propReq.setValue("0", forHTTPHeaderField: "Depth")

        let (_, resp) = try await session.data(for: propReq)
        guard let http = resp as? HTTPURLResponse else {
            throw WebDavError.httpStatus(-1, "无效响应")
        }

        if http.statusCode == 401 {
            throw WebDavError.unauthorized
        }

        if http.statusCode == 404 {
            // 尝试自动 MKCOL 创建远端工作目录
            let mkReq = makeRequest(url: rootURL, method: "MKCOL")
            let (_, mkResp) = try await session.data(for: mkReq)
            if let mkHttp = mkResp as? HTTPURLResponse, !(200...299).contains(mkHttp.statusCode) && mkHttp.statusCode != 405 {
                throw WebDavError.httpStatus(mkHttp.statusCode, "远端根目录不存在且无法自动创建")
            }
        } else if !(200...299).contains(http.statusCode) {
            throw WebDavError.httpStatus(http.statusCode, "PROPFIND 探测失败")
        }

        try await ensureRemoteFileDirectory(force: true)
        return "WebDAV 连接正常 (HTTP \(http.statusCode))，目录已就绪"
    }

    /// 确保远端存在 /file 子目录
    func ensureRemoteFileDirectory(force: Bool = false) async throws {
        if fileFolderEnsured && !force { return }
        let fileDirURL = try buildURL(segments: [AppConstants.remoteFileFolder])
        var propReq = makeRequest(url: fileDirURL, method: "PROPFIND")
        propReq.setValue("0", forHTTPHeaderField: "Depth")

        let (_, propResp) = try await session.data(for: propReq)
        if let http = propResp as? HTTPURLResponse {
            if http.statusCode == 401 { throw WebDavError.unauthorized }
            if (200...299).contains(http.statusCode) {
                fileFolderEnsured = true
                return
            }
        }

        let mkReq = makeRequest(url: fileDirURL, method: "MKCOL")
        let (_, mkResp) = try await session.data(for: mkReq)
        if let mkHttp = mkResp as? HTTPURLResponse {
            if mkHttp.statusCode == 401 { throw WebDavError.unauthorized }
            if (200...299).contains(mkHttp.statusCode) || mkHttp.statusCode == 405 {
                fileFolderEnsured = true
                return
            }
            throw WebDavError.httpStatus(mkHttp.statusCode, "创建 /file 目录失败")
        }
    }

    /// 拉取远端 SyncClipboard.json
    func getProfileDto() async throws -> ProfileDto {
        let jsonURL = try buildURL(segments: [AppConstants.remoteMetadataFileName])
        let req = makeRequest(url: jsonURL, method: "GET")
        let (data, resp) = try await session.data(for: req)

        guard let http = resp as? HTTPURLResponse else {
            throw WebDavError.httpStatus(-1, "无效响应")
        }
        if http.statusCode == 401 {
            throw WebDavError.unauthorized
        }
        if http.statusCode == 404 {
            // 对齐 SyncClipboard WebDavAdapter：远端尚无 SyncClipboard.json 时视为空文本 Profile
            return ProfileDto(
                type: .text,
                hash: CryptoHelper.sha256UpperHex(""),
                text: "",
                hasData: false
            )
        }
        guard (200...299).contains(http.statusCode) else {
            throw WebDavError.httpStatus(http.statusCode, "拉取 SyncClipboard.json 失败")
        }
        if data.isEmpty {
            return ProfileDto(type: .text, hash: CryptoHelper.sha256UpperHex(""), text: "", hasData: false)
        }
        return try JSONDecoder().decode(ProfileDto.self, from: data)
    }

    /// 推送 SyncClipboard.json
    func putProfileDto(_ dto: ProfileDto) async throws {
        let jsonURL = try buildURL(segments: [AppConstants.remoteMetadataFileName])
        var req = makeRequest(url: jsonURL, method: "PUT", contentType: "application/json; charset=utf-8")
        let encoder = JSONEncoder()
        let body = try encoder.encode(dto)

        let (_, resp) = try await session.upload(for: req, from: body)
        guard let http = resp as? HTTPURLResponse else {
            throw WebDavError.httpStatus(-1, "无效响应")
        }
        if http.statusCode == 401 { throw WebDavError.unauthorized }
        if http.statusCode == 404 || http.statusCode == 409 {
            // 可能父目录尚未建立，尝试初始化一次再重传
            _ = try? await testAndInitializeDirectories()
            req = makeRequest(url: jsonURL, method: "PUT", contentType: "application/json; charset=utf-8")
            let (_, retryResp) = try await session.upload(for: req, from: body)
            if let retryHttp = retryResp as? HTTPURLResponse, (200...299).contains(retryHttp.statusCode) {
                return
            }
        }
        guard (200...299).contains(http.statusCode) else {
            throw WebDavError.httpStatus(http.statusCode, "上传 SyncClipboard.json 失败")
        }
    }

    /// 上传二进制附件到 /file/{fileName}
    func putTransferFile(fileName: String, data: Data) async throws {
        try await ensureRemoteFileDirectory()
        let pureName = (fileName as NSString).lastPathComponent
        let fileURL = try buildURL(segments: [AppConstants.remoteFileFolder, pureName])
        let req = makeRequest(url: fileURL, method: "PUT", contentType: "application/octet-stream")

        let (_, resp) = try await session.upload(for: req, from: data)
        guard let http = resp as? HTTPURLResponse else {
            throw WebDavError.httpStatus(-1, "无效响应")
        }
        if http.statusCode == 401 { throw WebDavError.unauthorized }
        if http.statusCode == 404 || http.statusCode == 409 {
            try await ensureRemoteFileDirectory(force: true)
            let (_, retryResp) = try await session.upload(for: req, from: data)
            if let retryHttp = retryResp as? HTTPURLResponse, (200...299).contains(retryHttp.statusCode) {
                return
            }
        }
        guard (200...299).contains(http.statusCode) else {
            throw WebDavError.httpStatus(http.statusCode, "上传附件 \(pureName) 失败")
        }
    }

    /// 从 /file/{fileName} 下载附件数据
    func getTransferFile(fileName: String) async throws -> Data {
        let pureName = (fileName as NSString).lastPathComponent
        let fileURL = try buildURL(segments: [AppConstants.remoteFileFolder, pureName])
        let req = makeRequest(url: fileURL, method: "GET")
        let (data, resp) = try await session.data(for: req)

        guard let http = resp as? HTTPURLResponse else {
            throw WebDavError.httpStatus(-1, "无效响应")
        }
        if http.statusCode == 401 { throw WebDavError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            throw WebDavError.httpStatus(http.statusCode, "下载附件 \(pureName) 失败")
        }
        return data
    }
}
