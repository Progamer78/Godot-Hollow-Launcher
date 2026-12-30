#pragma once

#include <initializer_list>
#include <string_view>

namespace Hollow {

struct ProjectLaunchProfile {
    std::string_view project_name;
    std::string_view assembly_name;
    std::initializer_list<const char *> default_arguments;
};

inline constexpr ProjectLaunchProfile launch_profiles[] = {
    {"Slay the Spire 2", "sts2", {"--force-steam=off"}},
};

inline constexpr std::initializer_list<const char *> default_launch_arguments(
        std::string_view project_name, std::string_view assembly_name, bool has_custom_arguments) {
    if (!has_custom_arguments) {
        for (const auto &profile : launch_profiles) {
            if (profile.project_name == project_name && profile.assembly_name == assembly_name) {
                return profile.default_arguments;
            }
        }
    }
    return {};
}

}
