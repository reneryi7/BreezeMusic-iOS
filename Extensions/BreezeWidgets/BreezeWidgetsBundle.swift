import SwiftUI
import WidgetKit

@main
struct BreezeWidgetsBundle: WidgetBundle {
    var body: some Widget {
        BreezeNowPlayingWidget()
        BreezeLockScreenWidget()
        #if canImport(ActivityKit)
        BreezeLiveActivityWidget()
        #endif
        if #available(iOS 18.0, *) {
            BreezeRecognizeControlWidget()
            BreezePlayPauseControlWidget()
        }
    }
}
