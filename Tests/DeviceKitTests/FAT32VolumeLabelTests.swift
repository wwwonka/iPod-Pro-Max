import Foundation
import XCTest
@testable import DeviceKit

final class FAT32VolumeLabelTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-naming-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func image(fragmented: Bool = false, activeSecondFAT: Bool = false, label: Bool = true) throws -> URL {
        let url = try folder().appendingPathComponent("fat32.img")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let file = try FileHandle(forUpdating: url); defer { try? file.close() }
        let total = 32 + 2 * 512 + 65525
        try file.truncate(atOffset: UInt64(total * 512))
        var boot = Data(repeating: 0, count: 512)
        func put(_ value: Int, _ offset: Int, _ count: Int) { for i in 0..<count { boot[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) } }
        put(512,11,2);put(1,13,1);put(32,14,2);put(2,16,1);put(total,32,4);put(512,36,4);put(2,44,4)
        if activeSecondFAT { put(0x81,40,2) }
        boot[510] = 0x55;boot[511] = 0xaa
        try file.seek(toOffset:0);try file.write(contentsOf:boot)
        try file.seek(toOffset:6*512);try file.write(contentsOf:boot)
        for fat in 0..<2 {
            let base = UInt64((32 + fat * 512) * 512)
            try file.seek(toOffset: base + 8)
            let next: UInt32 = fragmented ? 5 : 0x0fffffff
            try file.write(contentsOf: withUnsafeBytes(of: next.littleEndian) { Data($0) })
            try file.seek(toOffset: base + 20)
            var end: UInt32 = 0x0fffffff
            if activeSecondFAT && fat == 0 { end = 2 } // ignored inactive FAT contains a cycle
            try file.write(contentsOf: withUnsafeBytes(of: end.littleEndian) { Data($0) })
        }
        var sector = Data(repeating:0,count:512)
        if fragmented {
            for offset in stride(from:0,to:512,by:32) { sector.replaceSubrange(offset..<(offset+11),with:Data("SENTINELTXT".utf8));sector[offset+11] = 0x20 }
            try file.seek(toOffset:1056*512);try file.write(contentsOf:sector)
            sector = Data(repeating:0,count:512)
        }
        if label {
            sector.replaceSubrange(0..<11,with:Data("OLD NAME   ".utf8));sector[11] = 0x28 // newfs_msdos adds the archive bit
            sector.replaceSubrange(32..<43,with:Data("KEEP    TXT".utf8));sector[43] = 0x20
        }
        try file.seek(toOffset:UInt64((1056 + (fragmented ? 3 : 0))*512));try file.write(contentsOf:sector)
        return url
    }
    func testLabelChangesOnlyElevenBytesAndPreservesBothBootSectors() throws {
        let url = try image()
        let before = try Data(contentsOf:url)
        let edit = try FAT32VolumeLabel.prepare(at:url,name:"iPod MiXeD")
        XCTAssertEqual(edit.previousName,"OLD NAME")
        try FAT32VolumeLabel.apply(edit,at:url)
        let after = try Data(contentsOf:url)
        let range = Int(edit.offset)..<(Int(edit.offset)+11)
        XCTAssertEqual(after.subdata(in:range),Data("iPod MiXeD ".utf8))
        for index in before.indices where !range.contains(index) { if before[index] != after[index] { XCTFail("Unrelated byte changed at \(index)");break } }
    }
    func testFragmentedRootUsesActiveFAT() throws {
        let url = try image(fragmented:true,activeSecondFAT:true)
        let edit = try FAT32VolumeLabel.prepare(at:url,name:"iPod")
        XCTAssertEqual(edit.offset,1059*512)
        try FAT32VolumeLabel.apply(edit,at:url)
        XCTAssertEqual(try FAT32VolumeLabel.prepare(at:url,name:"NEW").previousName,"iPod")
    }
    func testMissingLabelCreatesDirectoryEntryWithoutChangingBoot() throws {
        let url = try image(label:false)
        let edit = try FAT32VolumeLabel.prepare(at:url,name:"My iPod")
        XCTAssertNil(edit.previousName)
        try FAT32VolumeLabel.apply(edit,at:url)
        XCTAssertEqual(try FAT32VolumeLabel.prepare(at:url,name:"NEW").previousName,"My iPod")
    }
    func testChangedSectorIsRejectedBeforeWrite() throws {
        let url = try image()
        let edit = try FAT32VolumeLabel.prepare(at:url,name:"iPod")
        let file = try FileHandle(forUpdating:url);defer {try? file.close()}
        try file.seek(toOffset:edit.offset+100);try file.write(contentsOf:Data([42]))
        XCTAssertThrowsError(try FAT32VolumeLabel.apply(edit,at:url))
        XCTAssertEqual(try FAT32VolumeLabel.prepare(at:url,name:"NEW").previousName,"OLD NAME")
    }
    func testInvalidLabelsAndBootAreRejected() throws {
        for label in ["", "abcdefghijkl", "Éric", "iPod/Name", "a.b", " leading", "trailing ", "\u{7f}"] { XCTAssertThrowsError(try FAT32VolumeLabel.encoded(label),label) }
        XCTAssertEqual(try FAT32VolumeLabel.encoded("iPod 2"),Data("iPod 2     ".utf8))
        let url = try folder().appendingPathComponent("invalid.img")
        try Data(repeating:0,count:512).write(to:url)
        XCTAssertThrowsError(try FAT32VolumeLabel.prepare(at:url,name:"iPod"))
    }
}
