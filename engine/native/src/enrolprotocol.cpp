/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "enrolprotocol.h"

#include <charconv>
#include <cmath>
#include <cstdio>

namespace FaceUnlock
{
namespace
{
// Printable ASCII only: the text ends up on a terminal and in the settings page.
std::string cleanText(std::string_view text)
{
    std::string clean;
    for (const char c : text.substr(0, maxProgressLength)) {
        clean += (c >= 0x20 && c < 0x7f) ? c : ' ';
    }
    return clean;
}
}

std::string progressLine(std::string_view text)
{
    return "p " + cleanText(text) + '\n';
}

std::string encodingLine(const cv::Mat &feature)
{
    std::string line = "e";
    char number[32];
    for (int i = 0; i < int(feature.total()); ++i) {
        std::snprintf(number, sizeof(number), " %.9g", double(feature.at<float>(i)));
        line += number;
    }
    return line + '\n';
}

std::string resultLine(int code, std::string_view message)
{
    return "r " + std::to_string(code) + ' ' + cleanText(message) + '\n';
}

std::optional<EnrolLine> parseEnrolLine(std::string_view line)
{
    if (line.size() < 2 || line.size() > maxEnrolLine || line[1] != ' ') {
        return std::nullopt;
    }
    const std::string_view rest = line.substr(2);
    switch (line[0]) {
    case 'p':
        return EnrolLine{.kind = EnrolLine::Kind::Progress, .text = cleanText(rest), .feature = {}};
    case 'r': {
        int code = 0;
        const auto [end, error] = std::from_chars(rest.data(), rest.data() + rest.size(), code);
        if (error != std::errc() || code < 0 || code > 255) {
            return std::nullopt;
        }
        const std::string_view message = std::string_view(end, rest.data() + rest.size() - end);
        return EnrolLine{.kind = EnrolLine::Kind::Result, .text = cleanText(message.substr(message.starts_with(' ') ? 1 : 0)), .feature = {}, .code = code};
    }
    case 'e': {
        cv::Mat feature(1, featureLength, CV_32F);
        const char *position = rest.data();
        const char *const end = rest.data() + rest.size();
        for (int i = 0; i < featureLength; ++i) {
            if (i > 0) {
                if (position == end || *position != ' ') {
                    return std::nullopt;
                }
                ++position;
            }
            float value = 0;
            const auto [next, error] = std::from_chars(position, end, value);
            if (error != std::errc() || !std::isfinite(value)) {
                return std::nullopt;
            }
            feature.at<float>(i) = value;
            position = next;
        }
        if (position != end) {
            return std::nullopt;
        }
        return EnrolLine{.kind = EnrolLine::Kind::Encoding, .text = {}, .feature = feature};
    }
    default:
        return std::nullopt;
    }
}
}
