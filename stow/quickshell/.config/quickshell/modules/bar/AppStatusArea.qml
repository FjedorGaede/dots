import QtQuick
import QtQuick.Layouts

import qs.config

import qs.modules.bar.indicators
import qs.modules.recorder
import qs.modules.thoughts

// Pill left of the tray for app/background-service indicators (was
// StatusBar.qml). Implicit width 0 while every indicator is hidden — Bar.qml
// collapses the pill then.
RowLayout {
    id: root
    spacing: Theme.bar.iconSpacing

    RecordingIndicator {}
    ThoughtsIndicator {}
    ScreenShare {}
    Sunshine {}
    Setup {}
    Updates {}
    BenqRange {}
    // Add more status indicators here as needed
}
