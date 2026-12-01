import Foundation
@testable import ImageIOKit
import Synchronization
import Testing

struct ExifDateTests {
    /// What `ExifDate` used to make for every call, kept as the reference.
    private func formatter(in timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.timeZone = timeZone
        return formatter
    }

    /// Every month, day, hour, minute and second that EXIF can spell, across years and zones.
    private var samples: [(text: String, offset: String?)] {
        (0 ..< 2000).map { index in
            let parts: [CVarArg] = [1990 + index % 40, 1 + index % 12, 1 + index % 28, index % 24, index % 60, (index * 7) % 60]
            let offsets: [String?] = [nil, "+01:00", "-03:30", "+14:00", "+00:00"]
            return (String(format: "%04d:%02d:%02d %02d:%02d:%02d", arguments: parts), offsets[index % offsets.count])
        }
    }

    @Test func readsWhatAFormatterRead() throws {
        let fallback = try #require(TimeZone(identifier: "Europe/Paris"))
        for sample in samples {
            let zone = sample.offset.flatMap(ExifDate.timeZone(fromOffset:)) ?? fallback
            let expected = formatter(in: zone).date(from: sample.text)
            #expect(expected != nil)
            #expect(ExifDate.date(from: sample.text, offset: sample.offset, fallback: fallback) == expected, "\(sample.text) \(sample.offset ?? "")")
        }
    }

    @Test func writesWhatItReads() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        for sample in samples where sample.offset == nil {
            let date = try #require(ExifDate.date(from: sample.text, offset: nil, fallback: zone))
            #expect(ExifDate.string(from: date, in: zone) == formatter(in: zone).string(from: date))
            #expect(ExifDate.date(from: ExifDate.string(from: date, in: zone), offset: nil, fallback: zone) == date)
        }
        // Years are four digits, early ones included.
        let early = try #require(ExifDate.date(from: "0002:02:07 01:00:00", offset: "+00:00"))
        #expect(try ExifDate.string(from: early, in: #require(TimeZone(secondsFromGMT: 0))) == "0002:02:07 01:00:00")
    }

    @Test func refusesWhatIsNotADate() {
        for text in ["", "garbage", "0000:00:00 00:00:00", "    :  :     :  :  ", "2026-10-29 14:03:12", "2026:13:01 00:00:00",
                     // A formatter rolled these over to the next month or day.
                     "2026:02:30 10:00:00", "2026:10:29 24:00:00"]
        {
            #expect(ExifDate.date(from: text, offset: nil) == nil, "\(text)")
        }
    }

    @Test func canBeUsedFromManyThreadsAtOnce() {
        let texts = samples.map(\.text)
        let expected = texts.map { ExifDate.date(from: $0, offset: "+01:00") }
        let mismatches = Mutex(0)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for (index, text) in texts.enumerated() where ExifDate.date(from: text, offset: "+01:00") != expected[index] {
                mismatches.withLock { $0 += 1 }
            }
        }
        #expect(mismatches.withLock { $0 } == 0)
    }
}
