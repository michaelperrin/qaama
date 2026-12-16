import Foundation
@testable import LibraryKit
import Testing

struct FolderRenameTests {
    private let folder = UUID()

    @Test func theRenamedFolderAndWhatIsInsideItFollowOthersStay() {
        let rename = FolderRename(folderID: folder, from: "2026/Trip", to: "2026/Iceland")
        #expect(rename.path(after: "2026/Trip") == "2026/Iceland")
        #expect(rename.path(after: "2026/Trip/Day 1") == "2026/Iceland/Day 1")
        #expect(rename.path(after: "2026/Trips") == "2026/Trips", "a name that only starts the same is another folder")
        #expect(rename.path(after: "2026") == "2026")
    }

    @Test func onlyASubfolderOfTheSameFolderFollows() {
        let rename = FolderRename(folderID: folder, from: "Trip", to: "Iceland")
        #expect(rename.selection(after: .subfolder(folder, "Trip/Day 1")) == .subfolder(folder, "Iceland/Day 1"))
        let other = UUID()
        #expect(rename.selection(after: .subfolder(other, "Trip")) == .subfolder(other, "Trip"))
        #expect(rename.selection(after: .folder(folder)) == .folder(folder))
    }

    @Test func theSameRenameTwiceIsTwoChanges() {
        #expect(FolderRename(folderID: folder, from: "a", to: "b") != FolderRename(folderID: folder, from: "a", to: "b"))
    }
}
