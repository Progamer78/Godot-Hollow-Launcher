#include "core/version.h"

#if VERSION_MAJOR >= 4
#include "core/extension/gdextension.h"
#include "core/io/file_access.h"
#include "core/io/image.h"
#include "core/io/resource.h"
#include "core/object/class_db.h"
#include "core/string/print_string.h"
#include "servers/audio/audio_stream.h"

// Native GoZen (FFmpeg) GDExtension binaries are not bundled in Hollow.
// For games that ship gozen.gdextension, register matching Resource/AudioStream
// types that honestly report video/audio decoding as unavailable instead of
// breaking script compilation or crashing autoloads. Never claim playback works.
class GoZenVideo : public Resource {
    GDCLASS(GoZenVideo, Resource);

    bool warned = false;

protected:
    static void _bind_methods();

public:
    Error open(const String & = String()) {
        if (!warned) {
            warned = true;
            print_line("Hollow: GoZen video playback is unavailable in this build.");
        }
        return ERR_UNAVAILABLE;
    }
    void close() {}
    bool is_open() const { return false; }
    void enable_debug() {}
    void disable_debug() {}
    int64_t get_rotation() const { return 0; }
    int64_t get_padding() const { return 0; }
    double get_framerate() const { return 0.0; }
    Vector2i get_resolution() const { return Vector2i(); }
    Vector2i get_actual_resolution() const { return Vector2i(); }
    int64_t get_frame_count() const { return 0; }
    bool get_has_alpha() const { return false; }
    PackedInt32Array get_streams(int64_t = 0) const { return PackedInt32Array(); }
    int64_t get_chapter_count() const { return 0; }
    double get_chapter_start(int64_t = 0) const { return 0.0; }
    double get_chapter_end(int64_t = 0) const { return 0.0; }
    Dictionary get_chapter_metadata(int64_t = 0) const { return Dictionary(); }
    Dictionary get_stream_metadata(int64_t = 0) const { return Dictionary(); }
    String get_color_profile() const { return String(); }
    bool is_full_color_range() const { return false; }
    int64_t get_interlaced() const { return 0; }
    String get_pixel_format() const { return String(); }
    bool is_using_sws() const { return false; }
    double get_sar() const { return 1.0; }
    Ref<Image> get_y_data() const { return Ref<Image>(); }
    Ref<Image> get_u_data() const { return Ref<Image>(); }
    Ref<Image> get_v_data() const { return Ref<Image>(); }
    Ref<Image> get_a_data() const { return Ref<Image>(); }
    bool seek_frame(int64_t = 0) { return false; }
    bool next_frame(bool = false) { return false; }
};

void GoZenVideo::_bind_methods() {
    ClassDB::bind_method(D_METHOD("open", "path"), &GoZenVideo::open, DEFVAL(String()));
    ClassDB::bind_method(D_METHOD("close"), &GoZenVideo::close);
    ClassDB::bind_method(D_METHOD("is_open"), &GoZenVideo::is_open);
    ClassDB::bind_method(D_METHOD("enable_debug"), &GoZenVideo::enable_debug);
    ClassDB::bind_method(D_METHOD("disable_debug"), &GoZenVideo::disable_debug);
    ClassDB::bind_method(D_METHOD("get_rotation"), &GoZenVideo::get_rotation);
    ClassDB::bind_method(D_METHOD("get_padding"), &GoZenVideo::get_padding);
    ClassDB::bind_method(D_METHOD("get_framerate"), &GoZenVideo::get_framerate);
    ClassDB::bind_method(D_METHOD("get_resolution"), &GoZenVideo::get_resolution);
    ClassDB::bind_method(D_METHOD("get_actual_resolution"), &GoZenVideo::get_actual_resolution);
    ClassDB::bind_method(D_METHOD("get_frame_count"), &GoZenVideo::get_frame_count);
    ClassDB::bind_method(D_METHOD("get_has_alpha"), &GoZenVideo::get_has_alpha);
    ClassDB::bind_method(D_METHOD("get_streams", "stream_type"), &GoZenVideo::get_streams, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("get_chapter_count"), &GoZenVideo::get_chapter_count);
    ClassDB::bind_method(D_METHOD("get_chapter_start", "chapter"), &GoZenVideo::get_chapter_start, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("get_chapter_end", "chapter"), &GoZenVideo::get_chapter_end, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("get_chapter_metadata", "chapter"), &GoZenVideo::get_chapter_metadata, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("get_stream_metadata", "stream"), &GoZenVideo::get_stream_metadata, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("get_color_profile"), &GoZenVideo::get_color_profile);
    ClassDB::bind_method(D_METHOD("is_full_color_range"), &GoZenVideo::is_full_color_range);
    ClassDB::bind_method(D_METHOD("get_interlaced"), &GoZenVideo::get_interlaced);
    ClassDB::bind_method(D_METHOD("get_pixel_format"), &GoZenVideo::get_pixel_format);
    ClassDB::bind_method(D_METHOD("is_using_sws"), &GoZenVideo::is_using_sws);
    ClassDB::bind_method(D_METHOD("get_sar"), &GoZenVideo::get_sar);
    ClassDB::bind_method(D_METHOD("get_y_data"), &GoZenVideo::get_y_data);
    ClassDB::bind_method(D_METHOD("get_u_data"), &GoZenVideo::get_u_data);
    ClassDB::bind_method(D_METHOD("get_v_data"), &GoZenVideo::get_v_data);
    ClassDB::bind_method(D_METHOD("get_a_data"), &GoZenVideo::get_a_data);
    ClassDB::bind_method(D_METHOD("seek_frame", "frame_nr"), &GoZenVideo::seek_frame, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("next_frame", "skip"), &GoZenVideo::next_frame, DEFVAL(false));
}

class AudioStreamFFmpeg : public AudioStream {
    GDCLASS(AudioStreamFFmpeg, AudioStream);

protected:
    static void _bind_methods();

public:
    Error open(const String & = String(), int64_t = -1) { return ERR_UNAVAILABLE; }
    Ref<AudioStreamPlayback> instantiate_playback() override { return Ref<AudioStreamPlayback>(); }
    String get_stream_name() const override { return "AudioStreamFFmpeg (unavailable)"; }
    double get_length() const override { return 0.0; }
};

void AudioStreamFFmpeg::_bind_methods() {
    ClassDB::bind_method(D_METHOD("open", "path", "stream_id"), &AudioStreamFFmpeg::open, DEFVAL(String()), DEFVAL(-1));
}

static bool pack_declares_gozen() {
    Ref<FileAccess> f = FileAccess::open(GDExtension::get_extension_list_config_file(), FileAccess::READ);
    while (f.is_valid() && !f->eof_reached()) {
        const String line = f->get_line().strip_edges();
        if (line == "res://gozen.gdextension" || line.ends_with("/gozen.gdextension")) {
            return true;
        }
    }
    return FileAccess::exists("res://addons/gde_gozen/gozen.gdextension");
}

void hollow_register_unavailable_gozen() {
    if (!pack_declares_gozen()) {
        return;
    }
    bool registered = false;
    if (!ClassDB::class_exists("GoZenVideo")) {
        ClassDB::register_class<GoZenVideo>();
        registered = true;
    }
    if (!ClassDB::class_exists("AudioStreamFFmpeg")) {
        ClassDB::register_class<AudioStreamFFmpeg>();
        registered = true;
    }
    if (registered) {
        print_line("Godot Player: GoZen native video extension is unavailable; stub classes registered.");
    }
}
#endif
