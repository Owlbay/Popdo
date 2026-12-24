import RecordCommon
import SwiftUI

extension Registration {
    static let recordCommon = Registration(plugin: "record", components: [RecordControls.self], settings: [
        SettingsSection(component: "record.controls", slot: .below) { AnyView(CountdownRow($0)) },
    ])
}
