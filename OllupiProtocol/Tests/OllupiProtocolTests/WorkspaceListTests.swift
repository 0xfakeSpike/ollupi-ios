import Foundation
import Testing
@testable import OllupiProtocol

private func workspaceList(_ kinds: [String]) throws -> WorkspaceListResult {
    let rows = kinds.enumerated().map { index, kind in
        """
        {"id":"w\(index)","kind":"\(kind)","name":"Test","environmentId":"e","rootPath":"",
         "providers":{},"settings":{"permissions":{}},"createdAt":"2026-12-01T00:00:00Z",
         "updatedAt":"2026-12-13T00:00:00.123456789Z"}
        """
    }
    let json = #"{"seq":42,"data":[\#(rows.joined(separator: ","))]}"#
    return try JSONDecoder.makeProtocolDecoder().decode(WorkspaceListResult.self, from: Data(json.utf8))
}

@Test func workspaceListSkipsUnsupportedKinds() throws {
    let list = try workspaceList(["project", "radar", "hub", "future", "scratch"])
    #expect(list.seq == 42)
    #expect(list.data.map(\.id) == ["w0", "w2", "w4"])
    #expect(list.data.map(\.kind) == [.project, .hub, .scratch])
}

@Test func workspaceListRejectsMalformedRows() {
    for row in [#"{"kind":"project"}"#, #"{"kind":null}"#, #"{}"#] {
        let json = #"{"seq":42,"data":[\#(row)]}"#
        #expect(throws: DecodingError.self) {
            try JSONDecoder.makeProtocolDecoder().decode(WorkspaceListResult.self, from: Data(json.utf8))
        }
    }
}
