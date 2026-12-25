import SwiftUI

@main
struct JoyRouteApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var reminder = RenewReminder()

    var body: some Scene {
        WindowGroup {
            MapScreen().environmentObject(model).environmentObject(reminder)
        }
    }
}
