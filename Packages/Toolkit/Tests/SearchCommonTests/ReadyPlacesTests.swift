import Foundation
import SearchCommon
import Testing

/// 现成的位置有哪些、怎么排、怎么写（规格 search-scope 第 1 节）。
@Suite struct 现成的位置 {
    private static let home = URL.homeDirectory.path, clouds = home + "/Library/CloudStorage"

    @Test func 次序是个人_云盘_网盘_外接盘_网盘之间照名称() {
        var places = ReadyPlaces()
        #expect(places.paths == [Self.home])   // 都没问到
        places.volumes = ["/Volumes/归档盘"]; places.hasCloud = true
        places.setCloudDrives(["OneDrive-Personal", "GoogleDrive-10", ".DS_Store", "dropbox", "GoogleDrive-2", ".Trash"])
        #expect(places.paths == [Self.home, FolderNames.cloud] + ["dropbox", "GoogleDrive-2", "GoogleDrive-10", "OneDrive-Personal"].map { "\(Self.clouds)/\($0)" } + ["/Volumes/归档盘"])
    }
    @Test(arguments: [nil, [], [".DS_Store", ".localized"]] as [[String]?]) func 没有_读不了_只有点开头的_都没有网盘(_ names: [String]?) {
        var places = ReadyPlaces(); places.setCloudDrives(["Dropbox"]); places.setCloudDrives(names)
        #expect(places.cloudDrives.isEmpty && places == ReadyPlaces())
    }
    @Test func 网盘照磁盘上的名称写_列出来与存下的相同_个人文件夹不写用户名() {
        let drive = Self.clouds + "/GoogleDrive-someone@example.com"
        #expect(ReadyPlaces.title(of: drive) == "GoogleDrive-someone@example.com" && FolderNames.savedTitle(of: drive) == ReadyPlaces.title(of: drive))
        #expect(ReadyPlaces.title(of: "/Volumes/归档盘") == "归档盘" && ReadyPlaces.title(of: FolderNames.cloud) == FolderNames.title(of: FolderNames.cloud))
        #expect(ReadyPlaces.title(of: Self.home) != URL.homeDirectory.lastPathComponent && FolderNames.savedTitle(of: Self.home) == "个人")
    }
}
