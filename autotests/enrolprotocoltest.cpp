/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "enrolprotocol.h"

#include <QTest>

using namespace FaceUnlock;

namespace
{
std::string withoutNewline(std::string line)
{
    line.pop_back();
    return line;
}
}

class EnrolProtocolTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void encodingsRoundTrip()
    {
        cv::Mat feature(1, featureLength, CV_32F);
        cv::randn(feature, 0, 1);
        const auto line = parseEnrolLine(withoutNewline(encodingLine(feature)));
        QVERIFY(line);
        QCOMPARE(line->kind, EnrolLine::Kind::Encoding);
        QCOMPARE(cv::norm(line->feature, feature), 0.0);
    }

    void progressAndResult()
    {
        const auto progress = parseEnrolLine(withoutNewline(progressLine("Turn left\x1b[2J")));
        QVERIFY(progress);
        QCOMPARE(progress->kind, EnrolLine::Kind::Progress);
        QCOMPARE(progress->text, std::string("Turn left [2J"));

        const auto result = parseEnrolLine(withoutNewline(resultLine(13, "All frames were too dark")));
        QVERIFY(result);
        QCOMPARE(result->kind, EnrolLine::Kind::Result);
        QCOMPARE(result->code, 13);
        QCOMPARE(result->text, std::string("All frames were too dark"));
    }

    void rejectsBadLines_data()
    {
        QTest::addColumn<QString>("line");
        QTest::newRow("empty") << QString();
        QTest::newRow("unknown kind") << QStringLiteral("x hello");
        QTest::newRow("no space") << QStringLiteral("phello");
        QTest::newRow("result without code") << QStringLiteral("r done");
        QTest::newRow("negative code") << QStringLiteral("r -1 done");
        QTest::newRow("short encoding") << QStringLiteral("e 1 2 3");
        QString nan = QStringLiteral("e nan");
        QString longer = QStringLiteral("e 0");
        for (int i = 1; i < featureLength; ++i) {
            nan += QStringLiteral(" 0");
            longer += QStringLiteral(" 0");
        }
        QTest::newRow("not finite") << nan;
        QTest::newRow("long encoding") << longer + QStringLiteral(" 0");
        QTest::newRow("trailing text") << longer + QStringLiteral("x");
    }

    void rejectsBadLines()
    {
        QFETCH(QString, line);
        QVERIFY(!parseEnrolLine(line.toStdString()));
    }
};

QTEST_GUILESS_MAIN(EnrolProtocolTest)
#include "enrolprotocoltest.moc"
