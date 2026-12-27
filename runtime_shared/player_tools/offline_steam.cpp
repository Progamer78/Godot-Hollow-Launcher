#include "core/version.h"

#if VERSION_MAJOR >= 4
#include "core/config/engine.h"
#include "core/object/class_db.h"
#include "core/string/print_string.h"
#include <cstdlib>
#include <cstring>

// GodotSteam surface for games with a built-in offline mode. Register it only
// when Steam integration is detected. Live Steam services are unavailable.
class HollowOfflineSteam : public Object {
    GDCLASS(HollowOfflineSteam, Object);

protected:
    static void _bind_methods();

public:
    enum {
        CHAT_MEMBER_STATE_CHANGE_ENTERED = 1,
        CHAT_MEMBER_STATE_CHANGE_LEFT = 2,
        CHAT_MEMBER_STATE_CHANGE_KICKED = 8,
        CHAT_MEMBER_STATE_CHANGE_BANNED = 16,
        CHAT_ROOM_ENTER_RESPONSE_SUCCESS = 1,
        CHAT_ROOM_ENTER_RESPONSE_DOESNT_EXIST = 2,
        CHAT_ROOM_ENTER_RESPONSE_NOT_ALLOWED = 3,
        CHAT_ROOM_ENTER_RESPONSE_FULL = 4,
        CHAT_ROOM_ENTER_RESPONSE_ERROR = 5,
        CHAT_ROOM_ENTER_RESPONSE_BANNED = 6,
        CHAT_ROOM_ENTER_RESPONSE_LIMITED = 7,
        CHAT_ROOM_ENTER_RESPONSE_CLAN_DISABLED = 8,
        CHAT_ROOM_ENTER_RESPONSE_COMMUNITY_BAN = 9,
        CHAT_ROOM_ENTER_RESPONSE_MEMBER_BLOCKED_YOU = 10,
        CHAT_ROOM_ENTER_RESPONSE_YOU_BLOCKED_MEMBER = 11,
        LEADERBOARD_DATA_REQUEST_GLOBAL = 0,
        LEADERBOARD_DATA_REQUEST_GLOBAL_AROUND_USER = 1,
        LEADERBOARD_DATA_REQUEST_FRIENDS = 2,
        LOBBY_DISTANCE_FILTER_CLOSE = 0,
        LOBBY_DISTANCE_FILTER_FAR = 2,
        LOBBY_DISTANCE_FILTER_WORLDWIDE = 3,
        LOBBY_TYPE_FRIENDS_ONLY = 1,
        LOBBY_TYPE_PUBLIC = 2,
        P2P_SEND_RELIABLE = 2,
    };

    Dictionary steamInit(bool = false, int64_t = 0) {
        Dictionary result;
        result["status"] = 1;
        result["verbal"] = "Steam is unavailable in Hollow.";
        return result;
    }
    Dictionary steamInitEx(int64_t = 0, bool = false) { return steamInit(); }
    bool isSteamRunning() { return false; }
    void steamShutdown() {}
    bool loggedOn() { return false; }
    int64_t getSteamID() { return 0; }
    String getPersonaName() { return {}; }
    void run_callbacks() {}
    bool isSteamRunningOnSteamDeck() { return false; }
    bool setAchievement(const String &) { return false; }
    bool clearAchievement(const String &) { return false; }
    bool storeStats() { return false; }
    int setLeaderboardDetailsMax(int amount) { return CLAMP(amount, 0, 64); }
    void findLeaderboard(const String &) {}
    void downloadLeaderboardEntries(int, int, int, int64_t = 0) {}
    void uploadLeaderboardScore(int, bool, const PackedInt32Array &, int64_t = 0) {}
    int getLeaderboardEntryCount(int64_t = 0) { return 0; }
    String getFriendPersonaName(int64_t) { return {}; }
    void getPlayerAvatar(int, int64_t) {}
    void activateGameOverlayInviteDialog(int64_t) {}
    void addRequestLobbyListDistanceFilter(int) {}
    void addRequestLobbyListResultCountFilter(int) {}
    void requestLobbyList() {}
    void createLobby(int, int) {}
    void joinLobby(int64_t) {}
    void leaveLobby(int64_t) {}
    String getLobbyData(int64_t, const String &) { return {}; }
    bool setLobbyData(int64_t, const String &, const String &) { return false; }
    bool setLobbyJoinable(int64_t, bool) { return false; }
    bool setLobbyMemberLimit(int64_t, int) { return false; }
    bool setLobbyType(int64_t, int) { return false; }
    int64_t getLobbyMemberByIndex(int64_t, int) { return 0; }
    int64_t getLobbyOwner(int64_t) { return 0; }
    int getNumLobbyMembers(int64_t) { return 0; }
    bool acceptP2PSessionWithUser(int64_t) { return false; }
    bool closeP2PSessionWithUser(int64_t) { return false; }
    bool allowP2PPacketRelay(bool) { return false; }
    int getAvailableP2PPacketSize(int = 0) { return 0; }
    Dictionary readP2PPacket(int, int = 0) { return {}; }
    bool sendP2PPacket(int64_t, const PackedByteArray &, int, int = 0) { return false; }
};

void HollowOfflineSteam::_bind_methods() {
    ClassDB::bind_method(D_METHOD("steamInit", "retrieve_stats", "app_id"), &HollowOfflineSteam::steamInit, DEFVAL(false), DEFVAL(0));
    ClassDB::bind_method(D_METHOD("steamInitEx", "app_id", "embed_callbacks"), &HollowOfflineSteam::steamInitEx, DEFVAL(0), DEFVAL(false));
    ClassDB::bind_method(D_METHOD("isSteamRunning"), &HollowOfflineSteam::isSteamRunning);
    ClassDB::bind_method(D_METHOD("steamShutdown"), &HollowOfflineSteam::steamShutdown);
    ClassDB::bind_method(D_METHOD("loggedOn"), &HollowOfflineSteam::loggedOn);
    ClassDB::bind_method(D_METHOD("getSteamID"), &HollowOfflineSteam::getSteamID);
    ClassDB::bind_method(D_METHOD("getPersonaName"), &HollowOfflineSteam::getPersonaName);
    ClassDB::bind_method(D_METHOD("run_callbacks"), &HollowOfflineSteam::run_callbacks);
    ClassDB::bind_method(D_METHOD("isSteamRunningOnSteamDeck"), &HollowOfflineSteam::isSteamRunningOnSteamDeck);
    ClassDB::bind_method(D_METHOD("setAchievement", "achievement"), &HollowOfflineSteam::setAchievement);
    ClassDB::bind_method(D_METHOD("clearAchievement", "achievement"), &HollowOfflineSteam::clearAchievement);
    ClassDB::bind_method(D_METHOD("storeStats"), &HollowOfflineSteam::storeStats);
    ClassDB::bind_method(D_METHOD("setLeaderboardDetailsMax", "amount"), &HollowOfflineSteam::setLeaderboardDetailsMax);
    ClassDB::bind_method(D_METHOD("findLeaderboard", "leaderboard"), &HollowOfflineSteam::findLeaderboard);
    ClassDB::bind_method(D_METHOD("downloadLeaderboardEntries", "first", "last", "request", "leaderboard"), &HollowOfflineSteam::downloadLeaderboardEntries, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("uploadLeaderboardScore", "score", "keep_best", "details", "leaderboard"), &HollowOfflineSteam::uploadLeaderboardScore, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("getLeaderboardEntryCount", "leaderboard"), &HollowOfflineSteam::getLeaderboardEntryCount, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("getFriendPersonaName", "user"), &HollowOfflineSteam::getFriendPersonaName);
    ClassDB::bind_method(D_METHOD("getPlayerAvatar", "size", "user"), &HollowOfflineSteam::getPlayerAvatar);
    ClassDB::bind_method(D_METHOD("activateGameOverlayInviteDialog", "lobby"), &HollowOfflineSteam::activateGameOverlayInviteDialog);
    ClassDB::bind_method(D_METHOD("addRequestLobbyListDistanceFilter", "distance"), &HollowOfflineSteam::addRequestLobbyListDistanceFilter);
    ClassDB::bind_method(D_METHOD("addRequestLobbyListResultCountFilter", "count"), &HollowOfflineSteam::addRequestLobbyListResultCountFilter);
    ClassDB::bind_method(D_METHOD("requestLobbyList"), &HollowOfflineSteam::requestLobbyList);
    ClassDB::bind_method(D_METHOD("createLobby", "type", "limit"), &HollowOfflineSteam::createLobby);
    ClassDB::bind_method(D_METHOD("joinLobby", "lobby"), &HollowOfflineSteam::joinLobby);
    ClassDB::bind_method(D_METHOD("leaveLobby", "lobby"), &HollowOfflineSteam::leaveLobby);
    ClassDB::bind_method(D_METHOD("getLobbyData", "lobby", "key"), &HollowOfflineSteam::getLobbyData);
    ClassDB::bind_method(D_METHOD("setLobbyData", "lobby", "key", "value"), &HollowOfflineSteam::setLobbyData);
    ClassDB::bind_method(D_METHOD("setLobbyJoinable", "lobby", "joinable"), &HollowOfflineSteam::setLobbyJoinable);
    ClassDB::bind_method(D_METHOD("setLobbyMemberLimit", "lobby", "limit"), &HollowOfflineSteam::setLobbyMemberLimit);
    ClassDB::bind_method(D_METHOD("setLobbyType", "lobby", "type"), &HollowOfflineSteam::setLobbyType);
    ClassDB::bind_method(D_METHOD("getLobbyMemberByIndex", "lobby", "index"), &HollowOfflineSteam::getLobbyMemberByIndex);
    ClassDB::bind_method(D_METHOD("getLobbyOwner", "lobby"), &HollowOfflineSteam::getLobbyOwner);
    ClassDB::bind_method(D_METHOD("getNumLobbyMembers", "lobby"), &HollowOfflineSteam::getNumLobbyMembers);
    ClassDB::bind_method(D_METHOD("acceptP2PSessionWithUser", "user"), &HollowOfflineSteam::acceptP2PSessionWithUser);
    ClassDB::bind_method(D_METHOD("closeP2PSessionWithUser", "user"), &HollowOfflineSteam::closeP2PSessionWithUser);
    ClassDB::bind_method(D_METHOD("allowP2PPacketRelay", "allow"), &HollowOfflineSteam::allowP2PPacketRelay);
    ClassDB::bind_method(D_METHOD("getAvailableP2PPacketSize", "channel"), &HollowOfflineSteam::getAvailableP2PPacketSize, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("readP2PPacket", "size", "channel"), &HollowOfflineSteam::readP2PPacket, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("sendP2PPacket", "user", "packet", "send_type", "channel"), &HollowOfflineSteam::sendP2PPacket, DEFVAL(0));

    BIND_CONSTANT(CHAT_MEMBER_STATE_CHANGE_ENTERED);
    BIND_CONSTANT(CHAT_MEMBER_STATE_CHANGE_LEFT);
    BIND_CONSTANT(CHAT_MEMBER_STATE_CHANGE_KICKED);
    BIND_CONSTANT(CHAT_MEMBER_STATE_CHANGE_BANNED);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_SUCCESS);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_DOESNT_EXIST);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_NOT_ALLOWED);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_FULL);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_ERROR);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_BANNED);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_LIMITED);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_CLAN_DISABLED);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_COMMUNITY_BAN);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_MEMBER_BLOCKED_YOU);
    BIND_CONSTANT(CHAT_ROOM_ENTER_RESPONSE_YOU_BLOCKED_MEMBER);
    BIND_CONSTANT(LEADERBOARD_DATA_REQUEST_GLOBAL);
    BIND_CONSTANT(LEADERBOARD_DATA_REQUEST_GLOBAL_AROUND_USER);
    BIND_CONSTANT(LEADERBOARD_DATA_REQUEST_FRIENDS);
    BIND_CONSTANT(LOBBY_DISTANCE_FILTER_CLOSE);
    BIND_CONSTANT(LOBBY_DISTANCE_FILTER_FAR);
    BIND_CONSTANT(LOBBY_DISTANCE_FILTER_WORLDWIDE);
    BIND_CONSTANT(LOBBY_TYPE_FRIENDS_ONLY);
    BIND_CONSTANT(LOBBY_TYPE_PUBLIC);
    BIND_CONSTANT(P2P_SEND_RELIABLE);

    ADD_SIGNAL(MethodInfo("avatar_loaded", PropertyInfo(Variant::INT, "user"), PropertyInfo(Variant::INT, "size"), PropertyInfo(Variant::PACKED_BYTE_ARRAY, "buffer")));
    ADD_SIGNAL(MethodInfo("join_requested", PropertyInfo(Variant::INT, "lobby"), PropertyInfo(Variant::INT, "friend_id")));
    ADD_SIGNAL(MethodInfo("leaderboard_find_result", PropertyInfo(Variant::INT, "handle"), PropertyInfo(Variant::INT, "found")));
    ADD_SIGNAL(MethodInfo("leaderboard_score_uploaded", PropertyInfo(Variant::INT, "success"), PropertyInfo(Variant::INT, "handle"), PropertyInfo(Variant::DICTIONARY, "score")));
    ADD_SIGNAL(MethodInfo("leaderboard_scores_downloaded", PropertyInfo(Variant::STRING, "message"), PropertyInfo(Variant::INT, "handle"), PropertyInfo(Variant::ARRAY, "results")));
    ADD_SIGNAL(MethodInfo("lobby_chat_update", PropertyInfo(Variant::INT, "lobby"), PropertyInfo(Variant::INT, "changed"), PropertyInfo(Variant::INT, "making_change"), PropertyInfo(Variant::INT, "state")));
    ADD_SIGNAL(MethodInfo("lobby_created", PropertyInfo(Variant::INT, "result"), PropertyInfo(Variant::INT, "lobby")));
    ADD_SIGNAL(MethodInfo("lobby_joined", PropertyInfo(Variant::INT, "lobby"), PropertyInfo(Variant::INT, "permissions"), PropertyInfo(Variant::BOOL, "locked"), PropertyInfo(Variant::INT, "result")));
    ADD_SIGNAL(MethodInfo("lobby_match_list", PropertyInfo(Variant::ARRAY, "lobbies")));
    ADD_SIGNAL(MethodInfo("p2p_session_connect_fail", PropertyInfo(Variant::INT, "user"), PropertyInfo(Variant::INT, "error")));
    ADD_SIGNAL(MethodInfo("p2p_session_request", PropertyInfo(Variant::INT, "user")));
    ADD_SIGNAL(MethodInfo("persona_state_change", PropertyInfo(Variant::INT, "user"), PropertyInfo(Variant::INT, "flags")));
}

static HollowOfflineSteam *offline_steam = nullptr;

void hollow_register_offline_steam() {
    const char *enabled = std::getenv("HOLLOW_OFFLINE_STEAM");
    Engine *engine = Engine::get_singleton();
    if (!enabled || std::strcmp(enabled, "1") != 0 || engine->has_singleton("Steam")) {
        return;
    }
    ClassDB::register_class<HollowOfflineSteam>();
    offline_steam = memnew(HollowOfflineSteam);
    engine->add_singleton(Engine::Singleton("Steam", offline_steam, "HollowOfflineSteam"));
    print_line("Hollow: GodotSteam compatibility enabled. Steam is offline.");
}

void hollow_unregister_offline_steam() {
    if (offline_steam) {
        Engine::get_singleton()->remove_singleton("Steam");
        memdelete(offline_steam);
        offline_steam = nullptr;
    }
}
#endif
