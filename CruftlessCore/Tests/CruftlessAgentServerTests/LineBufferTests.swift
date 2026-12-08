import CruftlessAgentProtocol
import Foundation
import Testing

@Suite("Line Buffer Tests")
struct LineBufferTests {
    @Test("A newline flood yields no lines and keeps nothing pending", .timeLimit(.minutes(1)))
    func newlineFloodYieldsNoLines() throws {
        var buffer = AgentLineBuffer()
        for _ in 0 ..< 4 {
            #expect(try buffer.append(Data(repeating: 0x0A, count: AgentLineCodec.maxLineBytes)).isEmpty)
        }
        #expect(try buffer.append(Data("{}\n".utf8)) == [Data("{}".utf8)])
    }

    @Test("Many short lines in one chunk are all returned in order", .timeLimit(.minutes(1)))
    func manyShortLinesInOneChunk() throws {
        var buffer = AgentLineBuffer()
        let chunk = Data((0 ..< 100_000).map { "\($0)\n" }.joined().utf8)
        let lines = try buffer.append(chunk)
        #expect(lines.count == 100_000)
        #expect(lines.first == Data("0".utf8))
        #expect(lines.last == Data("99999".utf8))
    }

    @Test("A line split across chunks is reassembled")
    func lineSplitAcrossChunks() throws {
        var buffer = AgentLineBuffer()
        #expect(try buffer.append(Data("ab\ncd".utf8)) == [Data("ab".utf8)])
        #expect(try buffer.append(Data("ef\n\ngh".utf8)) == [Data("cdef".utf8)])
        #expect(try buffer.append(Data("\n".utf8)) == [Data("gh".utf8)])
    }

    @Test("A line at the cap passes and one byte more throws")
    func lineCapBoundary() throws {
        var fitting = AgentLineBuffer()
        let atCap = Data(repeating: 0x61, count: AgentLineCodec.maxLineBytes)
        #expect(try fitting.append(atCap + Data("\n".utf8)) == [atCap])

        var oversize = AgentLineBuffer()
        #expect(throws: AgentLineCodecError.lineTooLong(AgentLineCodec.maxLineBytes + 1)) {
            try oversize.append(atCap + Data("a".utf8))
        }
        var oversizeLine = AgentLineBuffer()
        #expect(throws: AgentLineCodecError.lineTooLong(AgentLineCodec.maxLineBytes + 1)) {
            try oversizeLine.append(atCap + Data("a\n".utf8))
        }
    }
}
