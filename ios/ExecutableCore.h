#pragma once
#include <array>
#include <cstdint>
#include <string>
#include <vector>
namespace PlayerExecutable {
bool stub_size(const uint8_t *header, size_t header_size, uint64_t file_size, uint64_t &needed);
bool candidates(const std::vector<uint8_t> &bytes, std::vector<std::array<uint8_t, 32>> &keys, std::string &error);
}
