import Foundation

struct RetryPolicy {
    var maxAttempts: Int = 3
    var baseDelayMs: Int = 200   // 退避起点;实际 = base * 2^(attempt-1)

    static let `default` = RetryPolicy()
}

actor GitLabClient {
    let instance: GitLabInstance
    private let token: String
    private let session: URLSession
    private let decoder: JSONDecoder
    private let retryPolicy: RetryPolicy

    init(instance: GitLabInstance,
         token: String,
         session: URLSession = .shared,
         retryPolicy: RetryPolicy = .default) {
        self.instance = instance
        self.token = token
        self.session = session
        self.retryPolicy = retryPolicy
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)

            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: value) {
                return date
            }

            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: value) {
                return date
            }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected GitLab ISO8601 date string."
            )
        }
        self.decoder = d
    }

    // MARK: - Public API

    func verifyToken() async throws -> UserDTO {
        let url = apiURL(path: "user")
        let (data, _) = try await sendWithRetry(makeRequest(url: url))
        do { return try decoder.decode(UserDTO.self, from: data) }
        catch { throw GitLabError.decoding(error) }
    }

    func listMyProjects() async throws -> [GLProject] {
        let firstURL = apiURL(path: "projects", query: [
            URLQueryItem(name: "membership", value: "true"),
            URLQueryItem(name: "per_page", value: "100"),
            URLQueryItem(name: "order_by", value: "last_activity_at"),
            URLQueryItem(name: "sort", value: "desc")
        ])
        let dtos: [ProjectDTO] = try await fetchAllPages(starting: firstURL)
        return dtos.map { $0.toModel(instanceId: instance.id) }
    }

    // MARK: - Pagination

    private func fetchAllPages<T: Decodable>(starting url: URL) async throws -> [T] {
        var collected: [T] = []
        var next: URL? = url
        while let current = next {
            let (data, http) = try await sendWithRetry(makeRequest(url: current))
            let page: [T]
            do { page = try decoder.decode([T].self, from: data) }
            catch { throw GitLabError.decoding(error) }
            collected.append(contentsOf: page)
            next = LinkHeader.nextURL(from: http.value(forHTTPHeaderField: "Link"))
        }
        return collected
    }

    // MARK: - Retry

    private func sendWithRetry(_ req: URLRequest) async throws
        -> (Data, HTTPURLResponse)
    {
        var attempt = 0
        var lastError: Error?
        while attempt < retryPolicy.maxAttempts {
            attempt += 1
            do {
                return try await sendOnce(req)
            } catch let err as GitLabError {
                switch err {
                case .unauthorized, .forbidden, .decoding:
                    throw err  // 不重试
                case .rateLimited(let retryAfter):
                    lastError = err
                    let waitMs = Int((retryAfter ?? 1.0) * 1000)
                    try? await Task.sleep(nanoseconds: UInt64(waitMs) * 1_000_000)
                case .transport, .httpStatus, .invalidURL:
                    lastError = err
                    let waitMs = retryPolicy.baseDelayMs * Int(pow(2.0, Double(attempt - 1)))
                    try? await Task.sleep(nanoseconds: UInt64(waitMs) * 1_000_000)
                }
            }
        }
        throw lastError ?? GitLabError.httpStatus(-1, body: nil)
    }

    // MARK: - Low level

    func apiURL(path: String, query: [URLQueryItem] = []) -> URL {
        var comps = URLComponents(url: instance.baseURL, resolvingAgainstBaseURL: false)!
        comps.path = (comps.path.isEmpty ? "" : comps.path) + "/api/v4/\(path)"
        if !query.isEmpty { comps.queryItems = query }
        return comps.url!
    }

    func makeRequest(url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    func sendOnce(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) }
        catch { throw GitLabError.transport(error) }
        guard let http = resp as? HTTPURLResponse else {
            throw GitLabError.httpStatus(-1, body: nil)
        }
        switch http.statusCode {
        case 200...299: return (data, http)
        case 401:       throw GitLabError.unauthorized
        case 403:       throw GitLabError.forbidden
        case 429:
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
            throw GitLabError.rateLimited(retryAfter: retry)
        default:
            let body = String(data: data, encoding: .utf8)
            throw GitLabError.httpStatus(http.statusCode, body: body)
        }
    }
}
