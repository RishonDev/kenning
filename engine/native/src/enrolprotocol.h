/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

// The service's answer to "enrol <user>", one line each: "p <progress>", "e <feature>" per
// encoding, then "r <code> <message>". Root reads it, so parsing trusts nothing.

#include <opencv2/core.hpp>

#include <optional>
#include <string>
#include <string_view>

namespace FaceUnlock
{
inline constexpr int featureLength = 128;
inline constexpr std::size_t maxEnrolLine = 4096;
inline constexpr std::size_t maxEnrolEncodings = 64;
inline constexpr std::size_t maxProgressLength = 200;

std::string progressLine(std::string_view text);
std::string encodingLine(const cv::Mat &feature);
std::string resultLine(int code, std::string_view message);

struct EnrolLine {
    enum class Kind {
        Progress,
        Encoding,
        Result
    } kind;
    std::string text; // progress, or the result's message
    cv::Mat feature;
    int code = 0;
};

// Without its newline.
std::optional<EnrolLine> parseEnrolLine(std::string_view line);
}
