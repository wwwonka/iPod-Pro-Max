import Foundation
import XCTest
@testable import iPodKit

final class DeviceNamingTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ippm-naming-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func device(simulated: Bool) throws -> IPodDevice {
        let root = try folder()
        try IPodDevice.createSimulatedIPod(at:root, modelNumber:"8513", name:"Original")
        let source = try XCTUnwrap(IPodDevice.detect(volume:root,simulated:true))
        return IPodDevice(id:source.id,mountPoint:root,volumeName:"ORIGINAL",modelInfo:source.modelInfo,generation:source.generation,sysInfo:source.sysInfo,firewireGUID:source.firewireGUID,serialNumber:source.serialNumber,extendedDBVersion:source.extendedDBVersion,artworkFormatsFromDevice:source.artworkFormatsFromDevice,isSimulated:simulated,databaseName:source.databaseName)
    }
    func testSimulatedRenameStoresExactITunesCaseWithoutVolumeOperation() throws {
        let dev = try device(simulated:true)
        _ = try DeviceName.rename(dev,to:"iPod MiXeD") {_,_ in XCTFail("Simulated folders must not rename their host disk");return dev.mountPoint}
        XCTAssertEqual(try dev.readDatabase().name,"iPod MiXeD")
        XCTAssertTrue(FileManager.default.fileExists(atPath:dev.mountPoint.path))
    }
    func testCancelledVolumeRenameRestoresOriginalDatabaseBytes() throws {
        let dev = try device(simulated:false), before = try Data(contentsOf:dev.iTunesDBURL)
        XCTAssertThrowsError(try DeviceName.rename(dev,to:"MiXeD") {_,_ in throw DeviceName.RenameFailure("Cancelled")})
        XCTAssertEqual(try Data(contentsOf:dev.iTunesDBURL),before)
    }
    func testPartialVolumeChangeRetainsMatchingITunesName() throws {
        let dev = try device(simulated:false)
        XCTAssertThrowsError(try DeviceName.rename(dev,to:"MiXeD") {_,_ in throw DeviceName.RenameFailure("Reconnect",volumeNameMayHaveChanged:true)})
        XCTAssertEqual(try dev.readDatabase().name,"MiXeD")
    }
    func testEveryGenerationAndColorResolvesToBundledAsset() throws {
        for gen in IPodGeneration.allCases {
            for color in [nil,"Silver","Black","White","Blue","Green","Gold","Pink","Purple","Red","Orange","Yellow","Space Gray","U2"] as [String?] {
                let name = DeviceIconCatalog.name(for:gen,color:color)
                let url = try XCTUnwrap(DeviceIconCatalog.url(named:name),"\(gen) / \(color ?? "unknown"): \(name)")
                XCTAssertTrue(try Data(contentsOf:url).starts(with:[137,80,78,71,13,10,26,10]))
            }
        }
        XCTAssertEqual(DeviceIconCatalog.name(for:.nano7,color:"Purple"),"iPod18-Purple")
        XCTAssertEqual(DeviceIconCatalog.name(for:.shuffle4,color:"Gold"),"iPod133D-Gold")
    }
}

extension DeviceNamingTests {
    func testPartialFATNameLimitsAllowReplacementAndDeletionInputs() {
        XCTAssertTrue(DeviceNameInputRules.fat.acceptsPartial("ABCDEFGHIJK"))
        XCTAssertFalse(DeviceNameInputRules.fat.acceptsPartial("ABCDEFGHIJKL"))
        XCTAssertTrue(DeviceNameInputRules.fat.acceptsPartial("iPod MiXeD"))
        XCTAssertFalse(DeviceNameInputRules.fat.acceptsPartial("iPod/Name"))
        XCTAssertFalse(DeviceNameInputRules.fat.acceptsPartial("Éric"))
        XCTAssertTrue(DeviceNameInputRules.fat.acceptsPartial(""))
        XCTAssertTrue(DeviceNameInputRules.general.acceptsPartial("Éric"))
    }
    func testPortableCustomIconContainerRoundTripsAndRejectsMalformedLengths() throws {
        var png = Data(repeating: 0, count: 32)
        png.replaceSubrange(0..<8, with: [137,80,78,71,13,10,26,10])
        png.replaceSubrange(16..<24, with: [0,0,2,0,0,0,2,0])
        let icns = try DeviceCustomIcon.encode(png512: png)
        XCTAssertEqual(DeviceCustomIcon.pngRepresentation(in: icns), png)
        XCTAssertNil(DeviceCustomIcon.pngRepresentation(in: Data(icns.dropLast())))
        XCTAssertThrowsError(try DeviceCustomIcon.encode(png512: Data("bad".utf8)))
        png[18] = 1
        XCTAssertThrowsError(try DeviceCustomIcon.encode(png512: png))
    }
}
