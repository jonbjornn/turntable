import XCTest
@testable import Turntable

final class GraphTests: XCTestCase {
    /// RealityKit gives no reason when it refuses a graph, so at least the wiring is checked here.
    func testEveryWireLeadsSomewhere() throws {
        let graphs = [Graph.lines] + [true, false].flatMap { [Graph.channel(repeats: $0), .normals(repeats: $0), .paint(repeats: $0), .litPaint(repeats: $0)] as [String] }
        for text in graphs {
            XCTAssertEqual(text.filter { $0 == "{" }.count, text.filter { $0 == "}" }.count)
            XCTAssertEqual(text.filter { $0 == "\"" }.count % 2, 0)
            var ends = Set<String>()
            for line in text.split(separator: "\n") {
                if line.hasPrefix("def Shader \"") { ends.insert("/Root/Graph/" + line.split(separator: "\"")[1] + ".outputs:out") }
                if let name = line.range(of: " inputs:"), !line.contains(".connect"), !text.contains("def Shader") || line.hasPrefix("asset") || line.hasPrefix("float") || line.hasPrefix("color3f") {
                    ends.insert("/Root/Graph.inputs:" + line[name.upperBound...].prefix { $0 != " " })
                }
            }
            let wires = text.components(separatedBy: ".connect = <").dropFirst().map { String($0.prefix { $0 != ">" }) }
            XCTAssertGreaterThan(wires.count, 1)
            for wire in wires { XCTAssertTrue(ends.contains(wire), "\(wire) leads nowhere") }
        }
    }
}

private extension String {
    static func channel(repeats: Bool) -> String { Graph.channel(repeats: repeats) }
    static func normals(repeats: Bool) -> String { Graph.normals(repeats: repeats) }
    static func paint(repeats: Bool) -> String { Graph.paint(repeats: repeats) }
    static func litPaint(repeats: Bool) -> String { Graph.litPaint(repeats: repeats) }
}
