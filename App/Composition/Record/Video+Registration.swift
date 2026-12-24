import RecordVideo
import SwiftUI

extension Registration {
    static let recordVideo = Registration(plugin: "record", components: [RecordVideo.self], settings: [
        SettingsSection(component: "record.video", slot: .page(order: 10)) { AnyView(UnfinishedRow($0)) },
    ])
}
