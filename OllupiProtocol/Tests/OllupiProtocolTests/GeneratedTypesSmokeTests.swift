import Foundation
import Testing

@testable import OllupiProtocol

/// Smoke test so the target has at least one source file; the real
/// suites come next to it.
@Suite
struct GeneratedTypesSmokeTests {
    @Test
    func itemRowDecodesFromFixtureShape() throws {
        let json = """
        {
            "id": "item-1",
            "turnId": "turn-1",
            "seq": 3,
            "startedAt": "2026-12-11T16:00:00Z",
            "status": "completed",
            "type": "agentMessage",
            "updated": 1,
            "annotations": true,
            "preparedExecution": {"mode": "suggest"}
        }
        """
        let row = try JSONDecoder.makeProtocolDecoder().decode(ItemRow.self, from: Data(json.utf8))
        #expect(row.id == "item-1")
        #expect(row.type == .agentMessage)
        #expect(row.annotations == .bool(true))
        #expect(row.preparedExecution != nil)
    }
}