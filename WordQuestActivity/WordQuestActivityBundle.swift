import WidgetKit
import SwiftUI

@main
struct WordQuestActivityBundle: WidgetBundle {
    var body: some Widget {
        TriviaLiveActivity()
        ContinueWidget()
    }
}
