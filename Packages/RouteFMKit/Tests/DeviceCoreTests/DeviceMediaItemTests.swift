import Foundation
import Testing
import UniformTypeIdentifiers
@testable import DeviceCore

@Suite struct DeviceMediaItemTests {
    private func item(_ name: String, _ type: UTType?, date: TimeInterval? = nil) -> DeviceMediaItem {
        DeviceMediaItem(id: name, name: name, contentType: type, size: 1, creationDate: date.map(Date.init(timeIntervalSince1970:)))
    }

    @Test func classifiesPhotosVideosAndSidecars() {
        #expect(item("IMG_0001.HEIC", .heic).kind == .photo)
        #expect(item("IMG_0002.JPG", .jpeg).kind == .photo)
        #expect(item("IMG_0003.MOV", .quickTimeMovie).kind == .video)
        #expect(item("IMG_0004.MP4", .mpeg4Movie).kind == .video)
        #expect(item("IMG_0001.AAE", UTType(filenameExtension: "aae")).kind == .other)
        #expect(item("unknown", nil).kind == .other)
    }

    @Test func sortsNewestFirstWithUndatedLast() {
        let items = [
            item("IMG_2.JPG", .jpeg, date: 100),
            item("IMG_10.JPG", .jpeg),
            item("IMG_3.JPG", .jpeg, date: 300),
            item("IMG_1.JPG", .jpeg),
            item("IMG_4.JPG", .jpeg, date: 100),
        ]
        #expect(items.newestFirst().map(\.name) == ["IMG_3.JPG", "IMG_2.JPG", "IMG_4.JPG", "IMG_1.JPG", "IMG_10.JPG"])
    }
}
