import XCTest
@testable import GitLabMenu

final class ModelsCodableTests: XCTestCase {

    private func roundtrip<T: Codable & Equatable>(_ value: T) throws -> T {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(value)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(T.self, from: data)
    }

    func testInstanceRoundtrip() throws {
        let inst = GitLabInstance(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            name: "Co",
            baseURL: URL(string: "https://gitlab.example.com")!,
            defaultCloneRoot: URL(fileURLWithPath: "/tmp/repos"),
            cloneProtocol: .https
        )
        XCTAssertEqual(try roundtrip(inst), inst)
    }

    func testAppConfigRoundtripWithDefaults() throws {
        var c = AppConfig.defaultEmpty
        c.instances = [
            GitLabInstance(
                id: UUID(),
                name: "x",
                baseURL: URL(string: "https://g.test")!,
                defaultCloneRoot: URL(fileURLWithPath: "/tmp/r"),
                cloneProtocol: .ssh
            )
        ]
        XCTAssertEqual(try roundtrip(c), c)
    }
}
