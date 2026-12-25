import SwiftUI

@main
struct JoyRouteApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            MapScreen().environmentObject(model)
        }
    }
}
