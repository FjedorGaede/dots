//@ pragma UseQApplication
import Quickshell
import QtQuick

import qs.modules.bar
import qs.modules.osd
import qs.modules.overlays
import qs.modules.recorder
import qs.modules.flasher
import qs.modules.homechat
import qs.modules.insta360
import qs.modules.notifications
import qs.services

// Wiring only. Layout: docs/REFACTOR.md §2 (config/ services/ components/
// modules/ lib/ scripts/).
//
// Every screen gets a bar; its popups (audio, wifi, calendar, ...) open on the
// screen you clicked (PanelService.isOpenOn). So does the home menu. The OSD,
// toasts and the other overlays exist once, on the main monitor (DisplayService.mainScreen,
// picked in the Displays menu).
//
// Variants creates windows for a screen and, when the screens / main monitor
// change, destroys them and creates fresh ones — never bind `screen:` of a live
// window to something that can change: Quickshell 0.3.1 segfaults in
// QWindow::setScreen (docs/GOTCHAS.md).
Scope {
    // Idle handling (dim/lock/screen-off/suspend, lock-before-sleep) — see services/IdleService.qml
    Component.onCompleted: IdleService.start()

    Variants {
        model: Quickshell.screens

        delegate: Bar {
            required property var modelData
            screen: modelData
        }
    }

    Variants {
        model: Quickshell.screens

        delegate: HomeMenu {
            required property var modelData
            screen: modelData
        }
    }

    Variants {
        model: DisplayService.mainScreen ? [DisplayService.mainScreen] : []

        delegate: Scope {
            id: main
            required property var modelData

            Osd { screen: main.modelData }

            DictationPill { screen: main.modelData }

            Toasts { screen: main.modelData }

            LanDevices { screen: main.modelData }

            Transcripts { screen: main.modelData }

            HomeChat { screen: main.modelData }

            RecorderMenu { screen: main.modelData }

            DisplaysMenu { screen: main.modelData }

            FlasherMenu { screen: main.modelData }

            Insta360Menu { screen: main.modelData }

            SetupMenu { screen: main.modelData }

            SharePicker { screen: main.modelData }
        }
    }

    // Webcam bubble while recording: on the screen of the recorded target
    // (picked per recording → new window each time, see above)
    Variants {
        model: RecorderService.bubbleShown ? [RecorderService.targetScreen] : []

        delegate: WebcamBubble {
            required property var modelData
            screen: modelData
        }
    }
}
