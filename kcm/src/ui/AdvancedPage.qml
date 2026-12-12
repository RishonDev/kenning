/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami

KCM.SimpleKCM {
    id: page

    title: i18nc("@title", "Recognition and Security")

    readonly property var settings: kcm.settings
    // Above this the match is looser than the 4.8 default by enough to let lookalikes and photos in
    readonly property real lenientCertainty: 5.0

    component HeaderMessage: Kirigami.InlineMessage {
        Layout.fillWidth: true
        position: Kirigami.InlineMessage.Position.Header
    }

    header: ColumnLayout {
        spacing: 0

        HeaderMessage {
            type: Kirigami.MessageType.Warning
            visible: !settings["core/abort_if_ssh"]
            text: i18n("Over SSH the person signing in is somewhere else, but the camera looks at whoever is in front of this computer. Anyone sitting here could approve a remote sudo.")
        }
        HeaderMessage {
            type: Kirigami.MessageType.Warning
            visible: settings["core/allow_outside_session"]
            text: i18n("Any program running as you can start sudo outside a sign-in session, including one started over SSH, and the camera will answer with whoever is in front of this computer.")
        }
        HeaderMessage {
            type: Kirigami.MessageType.Warning
            visible: !settings["core/password_after_boot"]
            text: i18n("Face unlock works right after a restart, so someone with your laptop and a face like yours, or with an ordinary webcam a photo of you, could sign in without ever knowing your password.")
        }
    }

    Kirigami.FormLayout {
        RowLayout {
            Kirigami.FormData.label: i18n("Match threshold:")
            QQC2.Label {
                text: i18nc("stricter face matching", "Strict")
            }
            QQC2.Slider {
                id: certainty
                Layout.preferredWidth: Kirigami.Units.gridUnit * 10
                // Cosine similarity 0.7 to 0.3; OpenCV's SFace sample accepts 0.363 (6.37).
                from: 3
                to: 7
                stepSize: 0.1
                value: settings["video/certainty"]
                onMoved: kcm.setValue("video/certainty", Math.round(value * 10) / 10)
            }
            QQC2.Label {
                text: i18nc("more lenient face matching", "Lenient")
            }
            Kirigami.ContextualHelpButton {
                toolTipText: i18n("Currently %1. Lower values only accept closer matches; the default is 4.8.", certainty.value.toFixed(1))
            }
        }
        RowLayout {
            visible: certainty.value > page.lenientCertainty
            spacing: Kirigami.Units.smallSpacing
            Layout.maximumWidth: Kirigami.Units.gridUnit * 20
            Kirigami.Icon {
                source: "dialog-warning"
                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                Layout.alignment: Qt.AlignTop
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font: Kirigami.Theme.smallFont
                text: i18n("Above 5.0, looser matches get in: people who look like you, such as close relatives, and photos of you.")
            }
        }
        QQC2.SpinBox {
            Kirigami.FormData.label: i18n("Give up after:")
            from: 1
            to: 30
            value: settings["video/timeout"]
            textFromValue: (value, locale) => i18np("%1 second", "%1 seconds", value)
            valueFromText: (text, locale) => parseInt(text)
            onValueModified: kcm.setValue("video/timeout", value)
        }
        RowLayout {
            Kirigami.FormData.label: i18n("Skip frames darker than:")
            spacing: 0
            QQC2.SpinBox {
                from: 0
                to: 100
                value: settings["video/dark_threshold"]
                textFromValue: (value, locale) => i18nc("percent", "%1%", value)
                valueFromText: (text, locale) => parseInt(text)
                onValueModified: kcm.setValue("video/dark_threshold", value)
            }
            Kirigami.ContextualHelpButton {
                toolTipText: i18n("The share of nearly black pixels above which an ordinary webcam's picture counts as too dark. A dark frame is still used if a face is clearly found in it. Infrared cameras light your face themselves, so a dark room doesn't matter to them; they only report too dark when covered.")
            }
        }

        Item {
            Kirigami.FormData.isSection: true
        }

        RowLayout {
            Kirigami.FormData.label: i18n("Messages:")
            spacing: 0
            QQC2.CheckBox {
                text: i18n("Say when face recognition starts")
                checked: settings["core/detection_notice"]
                onToggled: kcm.setValue("core/detection_notice", checked)
            }
            Kirigami.ContextualHelpButton {
                toolTipText: i18n("The login and lock screens start their animation from this message. Without it they look like they are only waiting for a password while the camera is on.")
            }
        }
        QQC2.CheckBox {
            text: i18n("Say who was recognized")
            checked: !settings["core/no_confirmation"]
            onToggled: kcm.setValue("core/no_confirmation", !checked)
        }

        Item {
            Kirigami.FormData.isSection: true
        }

        // Ticked means face unlock works there; all are off by default.
        RowLayout {
            Kirigami.FormData.label: i18n("Also use:")
            spacing: 0
            QQC2.CheckBox {
                text: i18n("When the lid is closed")
                checked: !settings["core/abort_if_lid_closed"]
                onToggled: kcm.setValue("core/abort_if_lid_closed", !checked)
            }
            Kirigami.ContextualHelpButton {
                toolTipText: i18n("With the lid closed the camera can't see anyone, so every sign-in would wait for face recognition to give up before asking for the password.")
            }
        }
        RowLayout {
            spacing: 0
            QQC2.CheckBox {
                text: i18n("Over SSH")
                checked: !settings["core/abort_if_ssh"]
                onToggled: kcm.setValue("core/abort_if_ssh", !checked)
            }
            Kirigami.ContextualHelpButton {
                toolTipText: i18n("Over SSH the person signing in is somewhere else, but the camera looks at whoever is in front of this computer, so anyone sitting here could approve a remote sudo. Unless this is checked, sudo and sign-ins over SSH skip face recognition and ask for the password.")
            }
        }
        RowLayout {
            spacing: 0
            QQC2.CheckBox {
                text: i18n("For sudo and administrator prompts outside a sign-in session")
                // Used over SSH means nothing is refused here, so it shows as used.
                checked: settings["core/allow_outside_session"] || !settings["core/abort_if_ssh"]
                enabled: settings["core/abort_if_ssh"]
                onToggled: kcm.setValue("core/allow_outside_session", checked)
            }
            Kirigami.ContextualHelpButton {
                toolTipText: i18n("On Plasma 6, terminals such as Konsole run outside a sign-in session, so unless this is checked sudo and administrator prompts there don't use your face. Kenning can't tell them apart from a program started over SSH. The lock screen and fingerprints aren't affected: a finger has to be put on the reader on purpose.")
            }
        }
        RowLayout {
            spacing: 0
            QQC2.CheckBox {
                text: i18n("Right after a restart, before you sign in with your password")
                checked: !settings["core/password_after_boot"]
                onToggled: kcm.setValue("core/password_after_boot", !checked)
            }
            Kirigami.ContextualHelpButton {
                toolTipText: i18n("Unless this is checked, it works like a phone: if your computer is stolen while switched off, your face alone can't sign in. Once you have signed in with your password, face unlock works until the next restart, also after signing out.")
            }
        }

        Item {
            Kirigami.FormData.isSection: true
        }

        QQC2.Label {
            Kirigami.FormData.label: i18n("Camera:")
            text: kcm.devicePath ? (kcm.colourCamera ? i18n("Ordinary webcam") : i18n("Infrared camera")) : i18n("Not configured")
        }
        QQC2.Label {
            visible: kcm.devicePath !== ""
            text: kcm.devicePath
            elide: Text.ElideMiddle
            Layout.maximumWidth: Kirigami.Units.gridUnit * 16
            color: Kirigami.ColorUtils.linearInterpolation(Kirigami.Theme.textColor, Kirigami.Theme.backgroundColor, 0.25)
            font: Kirigami.Theme.smallFont

            QQC2.ToolTip.text: kcm.devicePath
            QQC2.ToolTip.visible: truncated && hoverHandler.hovered
            HoverHandler {
                id: hoverHandler
            }
        }
    }
}
