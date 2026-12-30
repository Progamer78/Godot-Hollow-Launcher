#include "ProjectLaunchProfiles.h"

static_assert(*Hollow::default_launch_arguments("Slay the Spire 2", "sts2", false).begin()
              == std::string_view("--force-steam=off"));
static_assert(Hollow::default_launch_arguments("Slay the Spire 2", "sts2", true).size() == 0);
static_assert(Hollow::default_launch_arguments("Slay the Spire 2", "", false).size() == 0);
static_assert(Hollow::default_launch_arguments("Unrelated project", "sts2", false).size() == 0);

int main() {}
