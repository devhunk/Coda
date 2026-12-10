import SwiftUI
import WidgetKit

@main
struct ComusicWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        QuickPlayWidget()
    }
}
