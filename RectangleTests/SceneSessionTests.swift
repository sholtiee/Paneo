import XCTest
@testable import Paneo

@MainActor
final class SceneSessionTests: XCTestCase {
    func testSandboxRendersBundledJSAndSurvivesInvalidPreview() async throws {
        let url = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("Scenes/Examples/Orbits/scene.js"))
        let source = try String(contentsOf: url, encoding: .utf8)
        let manifest = try Data(contentsOf: url.deletingLastPathComponent().appendingPathComponent("manifest.json"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: manifest) as? [String:Any])
        let params = try XCTUnwrap(object["parameters"] as? [[String:Any]])
        var settings: [String:Any] = [:]
        for param in params { settings[try XCTUnwrap(param["id"] as? String)] = param["default"] }
        let live = SceneSession(source: source, parameters: try JSONSerialization.data(withJSONObject: settings))
        let broken = SceneSession(source: "while(true){}", parameters: Data("{}".utf8))
        defer { live.stop(); broken.stop() }
        func request(_ session: SceneSession, _ time: Double) async -> Result<Data,Error> {
            await withCheckedContinuation { wait in
                session.frame(time: time, size: CGSize(width: 1440, height: 900), cursor: nil) { wait.resume(returning: $0) }
            }
        }
        let first = await request(live,0)
        let bad = await request(broken,0)
        let next = await request(live,1.0/30)
        XCTAssertThrowsError(try bad.get())
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: first.get()) as? [String:Any])
        XCTAssertGreaterThan(try XCTUnwrap(frame["commands"] as? [Any]).count, 1)
        XCTAssertNotEqual(try first.get(),try next.get())
    }
}
