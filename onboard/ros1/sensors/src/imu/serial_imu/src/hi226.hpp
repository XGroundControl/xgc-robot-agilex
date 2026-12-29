// SPDX-License-Identifier: LicenseRef-XGC-NonCommercial-1.0
// HI91 framing and units: https://download.hipnuc.com/en/products/imu/cum/serial.html
#pragma once
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>

namespace hi226 {
using Byte = std::uint8_t;

struct Reading {
    std::array<float, 3> acceleration_g{};
    std::array<float, 3> rate_dps{};
    std::array<float, 4> quaternion_wxyz{};
    bool acceleration = false;
    bool rate = false;
    bool attitude = false;
};

namespace detail {
inline std::uint16_t word(const Byte* p) {
    return std::uint16_t(p[0]) | (std::uint16_t(p[1]) << 8);
}
inline float number(const Byte* p) {
    static_assert(sizeof(float) == 4 && std::numeric_limits<float>::is_iec559,
                  "HI91 requires IEEE 754 binary32");
    const std::uint32_t bits = word(p) | (std::uint32_t(word(p + 2)) << 16);
    float x;
    std::memcpy(&x, &bits, sizeof x);
    return x;
}
template<std::size_t N>
inline bool floats(const Byte* p, std::array<float, N>& out) {
    for (auto& x : out) {
        x = number(p);
        if (!std::isfinite(x)) return false;
        p += 4;
    }
    return true;
}
inline void axes(const Byte* p, float scale, std::array<float, 3>& out) {
    for (auto& x : out) {
        const int raw = word(p);
        x = (raw < 32768 ? raw : raw - 65536) / scale;
        p += 2;
    }
}
inline std::uint16_t checksum(const Byte* data, std::size_t count, std::uint16_t value = 0) {
    while (count--) {
        value ^= std::uint16_t(*data++) << 8;
        for (int i = 0; i != 8; ++i) {
            const bool high = (value & 0x8000u) != 0;
            value = std::uint16_t(value << 1);
            if (high) value ^= 0x1021u;
        }
    }
    return value;
}
inline bool payload(const Byte* p, std::size_t length, Reading& value) {
    if (!length) return false;
    if (p[0] == 0x91) {
        if (length != 76) return false;
        value.acceleration = floats(p + 12, value.acceleration_g);
        value.rate = floats(p + 24, value.rate_dps);
        value.attitude = floats(p + 60, value.quaternion_wxyz);
        return value.acceleration && value.rate && value.attitude;
    }
    // Older HI226 firmware groups length-specific items in one packet.
    // A packet owns all its fields. Do not reuse measurements from earlier packets.
    while (length) {
        const auto item = *p++;
        --length;
        std::size_t n = 0;
        switch (item) {
            case 0x90: n = 1; break;  // Device ID
            case 0xa0: case 0xb0: case 0xb1:
            case 0xc0: case 0xd0: n = 6; break;
            case 0xd1: n = 16; break;
            case 0xf0: n = 4; break;
            default: return false;
        }
        if (n > length) return false;
        if (item == 0xa0) {
            axes(p, 1000.0f, value.acceleration_g);
            value.acceleration = true;
        } else if (item == 0xb0 || item == 0xb1) {
            axes(p, 10.0f, value.rate_dps);
            value.rate = true;
        } else if (item == 0xd1) {
            if (!floats(p, value.quaternion_wxyz)) return false;
            value.attitude = true;
        }
        length -= n;
        p += n;
    }
    return value.acceleration || value.rate || value.attitude;
}
}  // namespace detail

class Reader {
    static constexpr std::size_t header = 6;
    std::array<Byte, header + 512> pending_{};
    std::size_t used_ = 0;

    void consume(std::size_t n) {
        used_ -= n;
        if (used_) std::memmove(pending_.data(), pending_.data() + n, used_);
    }

public:
    template<typename Emit>
    void feed(const Byte* bytes, std::size_t size, Emit emit) {
        for (std::size_t pos = 0; pos < size; ++pos) {
            pending_[used_++] = bytes[pos];
            while (used_) {
                const Byte* f = pending_.data();
                if (f[0] != 0x5a || (used_ > 1 && f[1] != 0xa5)) {
                    consume(1);
                    continue;
                }
                if (used_ < 4) break;
                const auto length = detail::word(f + 2);
                if (!length || length > pending_.size() - header) {
                    consume(1);
                    continue;
                }
                if (used_ < header + length) break;
                if (detail::checksum(f + header, length, detail::checksum(f, 4)) != detail::word(f + 4)) {
                    consume(1);
                    continue;
                }
                Reading sample;
                const bool accepted = detail::payload(f + header, length, sample);
                consume(header + length);
                if (accepted) emit(sample);
            }
        }
    }
};
}  // namespace hi226
