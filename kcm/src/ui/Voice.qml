/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtTextToSpeech

Item {
    id: voice

    readonly property bool available: tts.state !== TextToSpeech.Error && tts.engine !== ""

    function say(text) {
        // Queued: interrupting overlaps with speech-dispatcher, which stops asynchronously.
        if (available) {
            tts.enqueue(text);
        }
    }

    function stop() {
        tts.stop();
    }

    TextToSpeech {
        id: tts
        engine: "speechd"
        onStateChanged: {
            if (tts.state === TextToSpeech.Error && tts.engine === "speechd" && tts.availableEngines().includes("flite")) {
                tts.engine = "flite";
            }
        }
    }
}
