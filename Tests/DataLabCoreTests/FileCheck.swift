import XCTest
import DataLabCore

/// Prints readings for real files: DATALAB_FILES=/folder swift test --filter FileCheck
final class FileCheck: XCTestCase {
    func testPrintReadings() throws {
        guard let path = ProcessInfo.processInfo.environment["DATALAB_FILES"] else { throw XCTSkip("no folder given") }
        for name in try FileManager.default.contentsOfDirectory(atPath: path).sorted() {
            let url = URL(fileURLWithPath: path).appendingPathComponent(name)
            if let r = try? analyze(url) {
                let heard = try? detectTempoKey(url), m = r.mix
                print("READ|\(name)|\(heard?.bpm ?? 0)|\(heard?.key ?? "-")|\(m.loudness ?? -999)|\(m.truePeak ?? -999)|\(m.punch ?? -999)|\(m.range ?? -999)|\(m.width ?? -999)|\(m.correlation ?? -999)|\(m.lowEnd ?? -999)|\(m.monoLoss ?? -999)|\(m.clipped)|\(m.bands.map { String($0 ?? -999) }.joined(separator: ","))")
            } else { print("READ \(name): unreadable") }
        }
    }
}
