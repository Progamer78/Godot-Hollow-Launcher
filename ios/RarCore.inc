#pragma once
#include <archive.h>
#include <archive_entry.h>
#include <cstdio>
#include <cstdint>
#include <memory>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace PlayerRar {

struct Entry {
    std::string name;
    uint64_t size;
};

struct Destination {
    std::string path;
    uint64_t size;
};

using Reader = std::unique_ptr<archive, decltype(&archive_read_free)>;

static bool fail(archive *reader, std::string &message) {
    const char *detail = archive_error_string(reader);
    message = "Cannot read RAR archive.";
    if (detail && *detail) message += std::string(" ") + detail;
    return false;
}

template<class Visit>
static bool scan(const char *path, Visit visit, std::string &message) {
    Reader reader(archive_read_new(), archive_read_free);
    if (!reader) {
        message = "Cannot allocate a RAR reader.";
        return false;
    }
    archive *input = reader.get();
    if (archive_read_support_format_rar(input) != ARCHIVE_OK ||
        archive_read_support_format_rar5(input) != ARCHIVE_OK ||
        archive_read_open_filename(input, path, 256 * 1024) != ARCHIVE_OK) {
        return fail(input, message);
    }
    for (size_t count = 0; ; ++count) {
        archive_entry *header = nullptr;
        int status = archive_read_next_header(input, &header);
        if (status == ARCHIVE_EOF) return true;
        if (status != ARCHIVE_OK) return fail(input, message);
        if (count >= 100000) {
            message = "This RAR archive has too many entries.";
            return false;
        }
        if (archive_entry_is_encrypted(header)) {
            message = "Password-protected RAR archives must be extracted before importing.";
            return false;
        }
        int type = archive_entry_filetype(header);
        if (archive_entry_symlink(header) || archive_entry_hardlink(header) ||
            (type != AE_IFDIR && type != AE_IFREG)) {
            message = "This RAR archive contains a link or special file.";
            return false;
        }
        const char *name = archive_entry_pathname_utf8(header);
        if (!name) name = archive_entry_pathname(header);
        auto size = archive_entry_size(header);
        if (!name || std::char_traits<char>::length(name) > 16384 || size < 0) {
            message = "This RAR archive has an invalid file entry.";
            return false;
        }
        if (!visit(input, name, uint64_t(size), type == AE_IFDIR)) return false;
    }
}

template<class Progress>
static bool list(const char *path, std::vector<Entry> &files, Progress progress, std::string &message) {
    size_t names = 0;
    return scan(path, [&](archive *, const char *name, uint64_t size, bool directory) {
        if (!progress(0, 0)) {
            message = "RAR import cancelled.";
            return false;
        }
        if (!directory) {
            names += std::char_traits<char>::length(name);
            if (names > 16 * 1024 * 1024) {
                message = "The RAR file list is too large.";
                return false;
            }
            files.push_back({name, size});
        }
        return true;
    }, message);
}

template<class Progress>
static bool extract(const char *path, std::unordered_map<std::string, Destination> destinations,
                    Progress progress, std::string &message) {
    uint64_t total = 0;
    for (const auto &item : destinations) total += item.second.size;
    uint64_t done = 0;
    std::vector<char> buffer(256 * 1024);
    auto report = [&]() {
        if (progress(done, total)) return true;
        message = "RAR import cancelled.";
        return false;
    };
    bool extracted = scan(path, [&](archive *reader, const char *name, uint64_t size, bool directory) {
        if (!report()) return false;
        if (directory) return true;
        auto item = destinations.find(name);
        if (item == destinations.end()) return true;
        if (size != item->second.size) {
            message = "The RAR entry size changed during import.";
            return false;
        }
        const auto &output = item->second.path;
        FILE *file = std::fopen(output.c_str(), "wbx");
        if (!file) {
            message = "Cannot create a staged RAR file.";
            return false;
        }
        uint64_t left = size;
        bool ok = true;
        while (true) {
            auto read = archive_read_data(reader, buffer.data(), buffer.size());
            if (read < 0) {
                ok = fail(reader, message);
                break;
            }
            if (uint64_t(read) > left || (read == 0 && left != 0)) {
                message = "The RAR entry did not match its declared size.";
                ok = false;
                break;
            }
            if (read == 0) break;
            if (std::fwrite(buffer.data(), 1, size_t(read), file) != size_t(read)) {
                message = "Could not write the extracted game. Check available storage.";
                ok = false;
                break;
            }
            left -= uint64_t(read);
            done += uint64_t(read);
            if (!report()) {
                ok = false;
                break;
            }
        }
        if (std::fclose(file) != 0 && ok) {
            message = "Could not finish writing the extracted game. Check available storage.";
            ok = false;
        }
        if (!ok) std::remove(output.c_str());
        if (ok) destinations.erase(item);
        return ok;
    }, message);
    if (!extracted) return false;
    if (!destinations.empty()) {
        message = "The selected game files are missing from the RAR archive.";
        return false;
    }
    return report();
}

}
