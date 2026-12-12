/*
    SPDX-FileCopyrightText: 2026 Majd Abu Diab
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "engine.h"

#include <QTemporaryFile>
#include <QTest>

using namespace FaceUnlock;

namespace
{
std::string joined(const std::vector<std::string> &lines)
{
    std::string text;
    for (const std::string &line : lines) {
        text += line + '\n';
    }
    return text;
}
}

// sudo kenning test prints what the service sends back, so the report must carry the verdict and
// every number the command showed when it ran the scan itself.
class ScanReportTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void startsWithTheVerdict()
    {
        const ScanResult result{.code = Timeout, .bestScore = 7.5, .message = "Failure, timeout reached"};

        const std::vector<std::string> lines = scanReport(result, Config("/nonexistent"));

        QVERIFY(!lines.empty());
        QCOMPARE(lines.front(), std::string("Failure, timeout reached"));
    }

    void showsTheConfiguredThresholds()
    {
        QTemporaryFile file;
        QVERIFY(file.open());
        file.write("[video]\ncertainty = 5.5\ndetection_threshold = 0.65\n");
        file.close();
        const ScanResult result{.code = Recognized, .bestScore = 3.25, .message = "Identified face as alice"};

        const std::string text = joined(scanReport(result, Config(file.fileName().toStdString())));

        QVERIFY(text.find("3.25") != std::string::npos);
        QVERIFY(text.find("5.5") != std::string::npos);
        QVERIFY(text.find("0.65") != std::string::npos);
    }

    void carriesEveryStatistic()
    {
        const ScanStats stats{
            .cameraMs = 211.5,
            .networksMs = 48.25,
            .firstFrameMs = 1043.5,
            .detectMs = 377.75,
            .encodeMs = 91.125,
            .frames = 61,
            .darkFrames = 17,
            .brightFrames = 13,
            .faceFrames = 29,
            .bestDetection = 0.875,
            .closeFrames = 7,
            .widestFace = 0.625,
        };
        const ScanResult result{.code = Timeout, .bestScore = 6.5, .message = "Failure, timeout reached", .stats = stats};

        const std::string text = joined(scanReport(result, Config("/nonexistent")));

        for (const char *number : {"211.5", "48.25", "1043.5", "377.75", "91.125", "61", "17", "13", "29", "0.875", "7", "0.625"}) {
            QVERIFY2(text.find(number) != std::string::npos, number);
        }
    }

    // A photo held up to the camera fills the picture; nobody sits that close.
    void refusesFacesTooCloseToTheCamera()
    {
        cv::Mat face = cv::Mat::zeros(1, 15, CV_32F);
        face.at<float>(0, 2) = 400; // box width in a 640 wide picture

        QVERIFY(tooClose(face, 640, 0.5));
        QVERIFY(!tooClose(face, 640, 0.7));
        QVERIFY(!tooClose(face, 640, 0)); // turned off
        face.at<float>(0, 2) = 200;
        QVERIFY(!tooClose(face, 640, 0.5));
    }
};

QTEST_GUILESS_MAIN(ScanReportTest)
#include "scanreporttest.moc"
