import SwiftUI
import WidgetKit

@main
@MainActor
struct BreezeWidgetsLauncher {
    static func main() {
        if #available(iOS 18.0, *) {
            BreezeWidgetsBundleIOS18.main()
        } else {
            BreezeWidgetsBundleLegacy.main()
        }
    }
}

struct BreezeWidgetsBundleLegacy: WidgetBundle {
    var body: some Widget {
        BreezeNowPlayingWidget()
        BreezeLockScreenWidget()
        #if canImport(ActivityKit)
        BreezeLiveActivityWidget()
        #endif
    }
}

@available(iOS 18.0, *)
struct BreezeWidgetsBundleIOS18: WidgetBundle {
    var body: some Widget {
        BreezeNowPlayingWidget()
        BreezeLockScreenWidget()
        #if canImport(ActivityKit)
        BreezeLiveActivityWidget()
        #endif
        BreezeRecognizeControlWidget()
        BreezePlayPauseControlWidget()
    }
}
