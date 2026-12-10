#if os(iOS)
import SwiftUI
import WidgetKit

@main
enum ComusicIOSWidgetsMain {
    static func main() {
        #if canImport(ActivityKit)
        if #available(iOS 18.0, *) {
            ComusicIOSWidgetsBundleIOS18.main()
        } else {
            ComusicIOSWidgetsBundleLegacy.main()
        }
        #else
        ComusicIOSWidgetsBundleLegacy.main()
        #endif
    }
}

#if canImport(ActivityKit)
@available(iOS 18.0, *)
struct ComusicIOSWidgetsBundleIOS18: WidgetBundle {
    var body: some Widget {
        ComusicPlaybackLiveActivityWidget()
    }
}
#endif

struct ComusicIOSWidgetsBundleLegacy: WidgetBundle {
    var body: some Widget {
        #if canImport(ActivityKit)
        ComusicPlaybackLiveActivityLegacyWidget()
        #endif
    }
}
#endif
