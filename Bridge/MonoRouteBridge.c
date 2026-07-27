#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>

#include <math.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define BRIDGE_SAMPLE_RATE 48000.0
#define RING_CAPACITY 65536u
#define RING_MASK (RING_CAPACITY - 1u)
#define TARGET_FILL 2048u
#define MAX_FRAMES_PER_SLICE 4096u
#define DEFAULT_SINK_UID "MonoRoute Mic_2_UID"

typedef struct {
    AudioUnit input_unit;
    AudioUnit output_unit;
    AudioDeviceID source_device;
    AudioDeviceID sink_device;
    UInt32 source_channels;
    UInt32 left_channel;
    UInt32 right_channel;
    Float64 source_rate;
    AudioBufferList *capture_buffers;
    Float32 *ring;
    _Atomic uint64_t write_index;
    _Atomic uint64_t read_index;
    _Atomic uint64_t captured_frames;
    _Atomic uint64_t rendered_frames;
    _Atomic uint64_t input_errors;
    _Atomic uint64_t underflows;
    _Atomic uint64_t overflows;
    double read_position;
    bool primed;
} BridgeState;

static volatile sig_atomic_t g_running = 1;

static void handle_signal(int signal_number) {
    (void)signal_number;
    g_running = 0;
}

static void format_osstatus(OSStatus status, char buffer[64]) {
    UInt32 value = CFSwapInt32HostToBig((UInt32)status);
    char fourcc[5] = {0};
    memcpy(fourcc, &value, 4);
    bool printable = true;
    for (int i = 0; i < 4; ++i) {
        if (fourcc[i] < 32 || fourcc[i] > 126) {
            printable = false;
            break;
        }
    }
    if (printable) {
        snprintf(buffer, 64, "'%s' (%d)", fourcc, (int)status);
    } else {
        snprintf(buffer, 64, "%d", (int)status);
    }
}

static bool check_status(OSStatus status, const char *operation) {
    if (status == noErr) {
        return true;
    }
    char description[64];
    format_osstatus(status, description);
    fprintf(stderr, "MonoRoute Bridge: %s failed: %s\n", operation, description);
    return false;
}

static bool cfstring_to_utf8(CFStringRef string, char *buffer, size_t size) {
    if (string == NULL || size == 0) {
        return false;
    }
    return CFStringGetCString(string, buffer, (CFIndex)size, kCFStringEncodingUTF8);
}

static bool get_device_name(AudioDeviceID device, char *buffer, size_t size) {
    AudioObjectPropertyAddress address = {
        kAudioObjectPropertyName,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    CFStringRef name = NULL;
    UInt32 data_size = sizeof(name);
    OSStatus status = AudioObjectGetPropertyData(
        device, &address, 0, NULL, &data_size, &name);
    if (status != noErr || name == NULL) {
        return false;
    }
    bool converted = cfstring_to_utf8(name, buffer, size);
    CFRelease(name);
    return converted;
}

static AudioDeviceID get_default_input_device(void) {
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 data_size = sizeof(device);
    if (AudioObjectGetPropertyData(
            kAudioObjectSystemObject,
            &address,
            0,
            NULL,
            &data_size,
            &device) != noErr) {
        return kAudioObjectUnknown;
    }
    return device;
}

static bool get_preferred_input_channels(AudioDeviceID device,
                                         UInt32 *left,
                                         UInt32 *right) {
    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyPreferredChannelsForStereo,
        kAudioDevicePropertyScopeInput,
        kAudioObjectPropertyElementMain
    };
    UInt32 channels[2] = {0, 0};
    UInt32 data_size = sizeof(channels);
    if (!AudioObjectHasProperty(device, &address) ||
        AudioObjectGetPropertyData(
            device, &address, 0, NULL, &data_size, channels) != noErr ||
        channels[0] == 0 || channels[1] == 0) {
        return false;
    }
    *left = channels[0];
    *right = channels[1];
    return true;
}

static UInt32 get_channel_count(AudioDeviceID device, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyStreamConfiguration,
        scope,
        kAudioObjectPropertyElementMain
    };
    UInt32 data_size = 0;
    if (AudioObjectGetPropertyDataSize(device, &address, 0, NULL, &data_size) != noErr ||
        data_size < offsetof(AudioBufferList, mBuffers)) {
        return 0;
    }

    AudioBufferList *buffers = calloc(1, data_size);
    if (buffers == NULL) {
        return 0;
    }
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &data_size, buffers) != noErr) {
        free(buffers);
        return 0;
    }

    UInt32 channels = 0;
    for (UInt32 i = 0; i < buffers->mNumberBuffers; ++i) {
        channels += buffers->mBuffers[i].mNumberChannels;
    }
    free(buffers);
    return channels;
}

static Float64 get_nominal_rate(AudioDeviceID device) {
    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyNominalSampleRate,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    Float64 rate = 0;
    UInt32 data_size = sizeof(rate);
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &data_size, &rate) != noErr) {
        return 0;
    }
    return rate;
}

static AudioDeviceID find_device_by_name(const char *wanted_name,
                                         AudioObjectPropertyScope required_scope) {
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 data_size = 0;
    if (AudioObjectGetPropertyDataSize(
            kAudioObjectSystemObject, &address, 0, NULL, &data_size) != noErr) {
        return kAudioObjectUnknown;
    }

    AudioDeviceID *devices = malloc(data_size);
    if (devices == NULL) {
        return kAudioObjectUnknown;
    }
    if (AudioObjectGetPropertyData(
            kAudioObjectSystemObject, &address, 0, NULL, &data_size, devices) != noErr) {
        free(devices);
        return kAudioObjectUnknown;
    }

    AudioDeviceID partial_match = kAudioObjectUnknown;
    UInt32 count = data_size / sizeof(AudioDeviceID);
    for (UInt32 i = 0; i < count; ++i) {
        if (get_channel_count(devices[i], required_scope) == 0) {
            continue;
        }
        char name[256] = {0};
        if (!get_device_name(devices[i], name, sizeof(name))) {
            continue;
        }
        if (strcmp(name, wanted_name) == 0) {
            AudioDeviceID exact_match = devices[i];
            free(devices);
            return exact_match;
        }
        if (partial_match == kAudioObjectUnknown && strstr(name, wanted_name) != NULL) {
            partial_match = devices[i];
        }
    }
    free(devices);
    return partial_match;
}

static AudioDeviceID find_device_by_uid(const char *uid_text) {
    CFStringRef uid = CFStringCreateWithCString(
        kCFAllocatorDefault, uid_text, kCFStringEncodingUTF8);
    if (uid == NULL) {
        return kAudioObjectUnknown;
    }
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 data_size = sizeof(device);
    OSStatus status = AudioObjectGetPropertyData(
        kAudioObjectSystemObject,
        &address,
        sizeof(uid),
        &uid,
        &data_size,
        &device);
    CFRelease(uid);
    if (status != noErr) {
        return kAudioObjectUnknown;
    }
    return device;
}

static void list_devices(void) {
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 data_size = 0;
    if (!check_status(AudioObjectGetPropertyDataSize(
            kAudioObjectSystemObject, &address, 0, NULL, &data_size),
            "list audio devices")) {
        return;
    }
    AudioDeviceID *devices = malloc(data_size);
    if (devices == NULL) {
        return;
    }
    if (!check_status(AudioObjectGetPropertyData(
            kAudioObjectSystemObject, &address, 0, NULL, &data_size, devices),
            "read audio devices")) {
        free(devices);
        return;
    }
    UInt32 count = data_size / sizeof(AudioDeviceID);
    for (UInt32 i = 0; i < count; ++i) {
        char name[256] = "<unknown>";
        get_device_name(devices[i], name, sizeof(name));
        printf("%3u  in=%2u out=%2u  %8.1f Hz  %s\n",
               devices[i],
               get_channel_count(devices[i], kAudioDevicePropertyScopeInput),
               get_channel_count(devices[i], kAudioDevicePropertyScopeOutput),
               get_nominal_rate(devices[i]),
               name);
    }
    free(devices);
}

static OSStatus capture_callback(void *context,
                                 AudioUnitRenderActionFlags *action_flags,
                                 const AudioTimeStamp *timestamp,
                                 UInt32 bus_number,
                                 UInt32 frame_count,
                                 AudioBufferList *unused_output) {
    (void)bus_number;
    (void)unused_output;
    BridgeState *state = context;
    if (frame_count > MAX_FRAMES_PER_SLICE) {
        atomic_fetch_add_explicit(&state->input_errors, 1, memory_order_relaxed);
        return kAudio_ParamError;
    }

    for (UInt32 i = 0; i < state->capture_buffers->mNumberBuffers; ++i) {
        state->capture_buffers->mBuffers[i].mDataByteSize =
            frame_count * sizeof(Float32);
    }

    OSStatus status = AudioUnitRender(
        state->input_unit,
        action_flags,
        timestamp,
        1,
        frame_count,
        state->capture_buffers);
    if (status != noErr) {
        atomic_fetch_add_explicit(&state->input_errors, 1, memory_order_relaxed);
        return status;
    }

    uint64_t write = atomic_load_explicit(&state->write_index, memory_order_relaxed);
    uint64_t read = atomic_load_explicit(&state->read_index, memory_order_acquire);
    if (write + frame_count - read >= RING_CAPACITY - 1u) {
        atomic_fetch_add_explicit(&state->overflows, 1, memory_order_relaxed);
        return noErr;
    }

    const AudioBufferList *buffers = state->capture_buffers;
    if (buffers->mNumberBuffers == state->source_channels) {
        const Float32 *left = buffers->mBuffers[state->left_channel].mData;
        const Float32 *right = buffers->mBuffers[state->right_channel].mData;
        if (left == NULL || right == NULL) {
            atomic_fetch_add_explicit(&state->input_errors, 1, memory_order_relaxed);
            return noErr;
        }
        for (UInt32 frame = 0; frame < frame_count; ++frame) {
            state->ring[(write + frame) & RING_MASK] =
                0.5f * (left[frame] + right[frame]);
        }
    } else if (buffers->mNumberBuffers == 1 &&
               buffers->mBuffers[0].mNumberChannels >= state->source_channels) {
        const Float32 *interleaved = buffers->mBuffers[0].mData;
        if (interleaved == NULL) {
            atomic_fetch_add_explicit(&state->input_errors, 1, memory_order_relaxed);
            return noErr;
        }
        for (UInt32 frame = 0; frame < frame_count; ++frame) {
            size_t offset = (size_t)frame * state->source_channels;
            state->ring[(write + frame) & RING_MASK] =
                0.5f * (interleaved[offset + state->left_channel] +
                        interleaved[offset + state->right_channel]);
        }
    } else {
        atomic_fetch_add_explicit(&state->input_errors, 1, memory_order_relaxed);
        return noErr;
    }

    atomic_store_explicit(
        &state->write_index, write + frame_count, memory_order_release);
    atomic_fetch_add_explicit(
        &state->captured_frames, frame_count, memory_order_relaxed);
    return noErr;
}

static OSStatus render_callback(void *context,
                                AudioUnitRenderActionFlags *action_flags,
                                const AudioTimeStamp *timestamp,
                                UInt32 bus_number,
                                UInt32 frame_count,
                                AudioBufferList *output) {
    (void)action_flags;
    (void)timestamp;
    (void)bus_number;
    BridgeState *state = context;

    for (UInt32 buffer_index = 0; buffer_index < output->mNumberBuffers;
         ++buffer_index) {
        AudioBuffer *buffer = &output->mBuffers[buffer_index];
        if (buffer->mData != NULL) {
            memset(buffer->mData, 0, frame_count * sizeof(Float32));
            buffer->mDataByteSize = frame_count * sizeof(Float32);
        }
    }
    if (output->mNumberBuffers == 0 || output->mBuffers[0].mData == NULL) {
        return noErr;
    }

    uint64_t write = atomic_load_explicit(&state->write_index, memory_order_acquire);
    if (!state->primed) {
        if (write < TARGET_FILL + 2u) {
            atomic_fetch_add_explicit(&state->underflows, 1, memory_order_relaxed);
            return noErr;
        }
        state->read_position = (double)(write - TARGET_FILL);
        state->primed = true;
    }

    uint64_t read_floor = (uint64_t)state->read_position;
    double fill_error = (double)(write - read_floor) - (double)TARGET_FILL;
    double correction = fill_error * 0.0000002;
    if (correction > 0.0015) {
        correction = 0.0015;
    } else if (correction < -0.0015) {
        correction = -0.0015;
    }
    double step = (state->source_rate / BRIDGE_SAMPLE_RATE) * (1.0 + correction);

    Float32 *samples = output->mBuffers[0].mData;
    UInt32 produced = 0;
    for (; produced < frame_count; ++produced) {
        uint64_t position = (uint64_t)state->read_position;
        if (position + 1u >= write) {
            state->primed = false;
            atomic_fetch_add_explicit(&state->underflows, 1, memory_order_relaxed);
            break;
        }
        double fraction = state->read_position - (double)position;
        Float32 first = state->ring[position & RING_MASK];
        Float32 second = state->ring[(position + 1u) & RING_MASK];
        samples[produced] =
            first + (Float32)(fraction * (double)(second - first));
        state->read_position += step;
    }

    atomic_store_explicit(
        &state->read_index, (uint64_t)state->read_position, memory_order_release);
    atomic_fetch_add_explicit(
        &state->rendered_frames, produced, memory_order_relaxed);
    return noErr;
}

static AudioUnit create_hal_unit(void) {
    AudioComponentDescription description = {
        .componentType = kAudioUnitType_Output,
        .componentSubType = kAudioUnitSubType_HALOutput,
        .componentManufacturer = kAudioUnitManufacturer_Apple,
        .componentFlags = 0,
        .componentFlagsMask = 0
    };
    AudioComponent component = AudioComponentFindNext(NULL, &description);
    if (component == NULL) {
        fprintf(stderr, "MonoRoute Bridge: AUHAL component was not found\n");
        return NULL;
    }
    AudioUnit unit = NULL;
    if (!check_status(AudioComponentInstanceNew(component, &unit),
                      "create AUHAL instance")) {
        return NULL;
    }
    return unit;
}

static AudioBufferList *allocate_capture_buffers(UInt32 channel_count) {
    size_t list_size =
        offsetof(AudioBufferList, mBuffers) + channel_count * sizeof(AudioBuffer);
    AudioBufferList *list = calloc(1, list_size);
    if (list == NULL) {
        return NULL;
    }
    list->mNumberBuffers = channel_count;
    for (UInt32 channel = 0; channel < channel_count; ++channel) {
        list->mBuffers[channel].mNumberChannels = 1;
        list->mBuffers[channel].mDataByteSize =
            MAX_FRAMES_PER_SLICE * sizeof(Float32);
        list->mBuffers[channel].mData =
            calloc(MAX_FRAMES_PER_SLICE, sizeof(Float32));
        if (list->mBuffers[channel].mData == NULL) {
            for (UInt32 previous = 0; previous < channel; ++previous) {
                free(list->mBuffers[previous].mData);
            }
            free(list);
            return NULL;
        }
    }
    return list;
}

static void free_capture_buffers(AudioBufferList *list) {
    if (list == NULL) {
        return;
    }
    for (UInt32 i = 0; i < list->mNumberBuffers; ++i) {
        free(list->mBuffers[i].mData);
    }
    free(list);
}

static bool configure_input(BridgeState *state) {
    state->input_unit = create_hal_unit();
    if (state->input_unit == NULL) {
        return false;
    }
    UInt32 enabled = 1;
    UInt32 disabled = 0;
    UInt32 max_frames = MAX_FRAMES_PER_SLICE;
    if (!check_status(AudioUnitSetProperty(
            state->input_unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input,
            1,
            &enabled,
            sizeof(enabled)),
            "enable input capture") ||
        !check_status(AudioUnitSetProperty(
            state->input_unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output,
            0,
            &disabled,
            sizeof(disabled)),
            "disable source output") ||
        !check_status(AudioUnitSetProperty(
            state->input_unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &state->source_device,
            sizeof(state->source_device)),
            "select input source") ||
        !check_status(AudioUnitSetProperty(
            state->input_unit,
            kAudioUnitProperty_MaximumFramesPerSlice,
            kAudioUnitScope_Global,
            0,
            &max_frames,
            sizeof(max_frames)),
            "set input maximum frame slice")) {
        return false;
    }

    AudioStreamBasicDescription format = {
        .mSampleRate = state->source_rate,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags =
            kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
        .mBytesPerPacket = sizeof(Float32),
        .mFramesPerPacket = 1,
        .mBytesPerFrame = sizeof(Float32),
        .mChannelsPerFrame = state->source_channels,
        .mBitsPerChannel = 32
    };
    if (!check_status(AudioUnitSetProperty(
            state->input_unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output,
            1,
            &format,
            sizeof(format)),
            "set input client format")) {
        return false;
    }

    AURenderCallbackStruct callback = {
        .inputProc = capture_callback,
        .inputProcRefCon = state
    };
    if (!check_status(AudioUnitSetProperty(
            state->input_unit,
            kAudioOutputUnitProperty_SetInputCallback,
            kAudioUnitScope_Global,
            0,
            &callback,
            sizeof(callback)),
            "install input capture callback")) {
        return false;
    }
    return check_status(AudioUnitInitialize(state->input_unit),
                        "initialize input capture");
}

static bool configure_output(BridgeState *state) {
    state->output_unit = create_hal_unit();
    if (state->output_unit == NULL) {
        return false;
    }
    UInt32 enabled = 1;
    UInt32 disabled = 0;
    UInt32 max_frames = MAX_FRAMES_PER_SLICE;
    if (!check_status(AudioUnitSetProperty(
            state->output_unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output,
            0,
            &enabled,
            sizeof(enabled)),
            "enable MonoRoute sink output") ||
        !check_status(AudioUnitSetProperty(
            state->output_unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input,
            1,
            &disabled,
            sizeof(disabled)),
            "disable MonoRoute sink input") ||
        !check_status(AudioUnitSetProperty(
            state->output_unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &state->sink_device,
            sizeof(state->sink_device)),
            "select MonoRoute hidden sink") ||
        !check_status(AudioUnitSetProperty(
            state->output_unit,
            kAudioUnitProperty_MaximumFramesPerSlice,
            kAudioUnitScope_Global,
            0,
            &max_frames,
            sizeof(max_frames)),
            "set MonoRoute maximum frame slice")) {
        return false;
    }

    AudioStreamBasicDescription format = {
        .mSampleRate = BRIDGE_SAMPLE_RATE,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagsNativeFloatPacked,
        .mBytesPerPacket = sizeof(Float32),
        .mFramesPerPacket = 1,
        .mBytesPerFrame = sizeof(Float32),
        .mChannelsPerFrame = 1,
        .mBitsPerChannel = 32
    };
    if (!check_status(AudioUnitSetProperty(
            state->output_unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            0,
            &format,
            sizeof(format)),
            "set MonoRoute sink format")) {
        return false;
    }

    AURenderCallbackStruct callback = {
        .inputProc = render_callback,
        .inputProcRefCon = state
    };
    if (!check_status(AudioUnitSetProperty(
            state->output_unit,
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            0,
            &callback,
            sizeof(callback)),
            "install MonoRoute render callback")) {
        return false;
    }
    return check_status(AudioUnitInitialize(state->output_unit),
                        "initialize MonoRoute sink");
}

static void cleanup(BridgeState *state) {
    if (state->input_unit != NULL) {
        AudioOutputUnitStop(state->input_unit);
        AudioUnitUninitialize(state->input_unit);
        AudioComponentInstanceDispose(state->input_unit);
    }
    if (state->output_unit != NULL) {
        AudioOutputUnitStop(state->output_unit);
        AudioUnitUninitialize(state->output_unit);
        AudioComponentInstanceDispose(state->output_unit);
    }
    free_capture_buffers(state->capture_buffers);
    free(state->ring);
}

static void print_usage(const char *program) {
    fprintf(stderr,
            "Usage: %s [--source NAME | --source-uid UID] "
            "[--left N --right N] [--parent-pid PID] [--list]\n"
            "\n"
            "Defaults:\n"
            "  source: current macOS default input (read only)\n"
            "  channels: the device's preferred stereo pair, or 1/2\n",
            program);
}

int main(int argc, char **argv) {
    const char *source_name = NULL;
    const char *source_uid = NULL;
    UInt32 left_channel = 0;
    UInt32 right_channel = 0;
    pid_t expected_parent_pid = 0;

    for (int i = 1; i < argc; ++i) {
        if (strcmp(argv[i], "--list") == 0) {
            list_devices();
            return 0;
        } else if (strcmp(argv[i], "--source") == 0 && i + 1 < argc) {
            source_name = argv[++i];
        } else if (strcmp(argv[i], "--source-uid") == 0 && i + 1 < argc) {
            source_uid = argv[++i];
        } else if (strcmp(argv[i], "--left") == 0 && i + 1 < argc) {
            left_channel = (UInt32)strtoul(argv[++i], NULL, 10);
        } else if (strcmp(argv[i], "--right") == 0 && i + 1 < argc) {
            right_channel = (UInt32)strtoul(argv[++i], NULL, 10);
        } else if (strcmp(argv[i], "--parent-pid") == 0 && i + 1 < argc) {
            expected_parent_pid = (pid_t)strtol(argv[++i], NULL, 10);
            if (expected_parent_pid <= 1) {
                fprintf(stderr, "MonoRoute Bridge: invalid parent PID\n");
                return 2;
            }
        } else {
            print_usage(argv[0]);
            return 2;
        }
    }

    if ((left_channel == 0) != (right_channel == 0)) {
        fprintf(stderr,
                "MonoRoute Bridge: specify both --left and --right, "
                "using one-based channel numbers\n");
        return 2;
    }

    BridgeState state = {0};
    if (source_uid != NULL) {
        state.source_device = find_device_by_uid(source_uid);
    } else if (source_name != NULL) {
        state.source_device =
            find_device_by_name(source_name, kAudioDevicePropertyScopeInput);
    } else {
        state.source_device = get_default_input_device();
    }
    if (state.source_device == kAudioObjectUnknown) {
        fprintf(stderr, "MonoRoute Bridge: the requested input device was not found\n");
        fprintf(stderr, "Run with --list to see available devices.\n");
        return 1;
    }
    state.sink_device = find_device_by_uid(DEFAULT_SINK_UID);
    if (state.sink_device == kAudioObjectUnknown) {
        fprintf(stderr,
                "MonoRoute Bridge: hidden sink \"%s\" was not found; "
                "install MonoRouteMic.driver first\n",
                DEFAULT_SINK_UID);
        return 1;
    }

    state.source_channels =
        get_channel_count(state.source_device, kAudioDevicePropertyScopeInput);
    UInt32 sink_channels =
        get_channel_count(state.sink_device, kAudioDevicePropertyScopeOutput);
    state.source_rate = get_nominal_rate(state.source_device);
    Float64 sink_rate = get_nominal_rate(state.sink_device);

    if (left_channel == 0) {
        if (state.source_channels == 1) {
            left_channel = 1;
            right_channel = 1;
        } else if (!get_preferred_input_channels(
                       state.source_device, &left_channel, &right_channel) ||
                   left_channel > state.source_channels ||
                   right_channel > state.source_channels) {
            left_channel = 1;
            right_channel = 2;
        }
    }
    state.left_channel = left_channel - 1;
    state.right_channel = right_channel - 1;

    if (state.left_channel >= state.source_channels ||
        state.right_channel >= state.source_channels) {
        fprintf(stderr,
                "MonoRoute Bridge: source only has %u input channels; "
                "requested %u/%u\n",
                state.source_channels,
                left_channel,
                right_channel);
        return 1;
    }
    if (sink_channels != 1 || fabs(sink_rate - BRIDGE_SAMPLE_RATE) > 0.5) {
        fprintf(stderr,
                "MonoRoute Bridge: sink format is %u channel(s) at %.1f Hz; "
                "expected mono at 48000 Hz\n",
                sink_channels,
                sink_rate);
        return 1;
    }
    if (state.source_rate <= 0) {
        fprintf(stderr, "MonoRoute Bridge: could not read source sample rate\n");
        return 1;
    }

    state.ring = calloc(RING_CAPACITY, sizeof(Float32));
    state.capture_buffers = allocate_capture_buffers(state.source_channels);
    if (state.ring == NULL || state.capture_buffers == NULL) {
        fprintf(stderr, "MonoRoute Bridge: failed to allocate audio buffers\n");
        cleanup(&state);
        return 1;
    }

    if (!configure_input(&state) || !configure_output(&state)) {
        cleanup(&state);
        return 1;
    }

    char source_display_name[256] = {0};
    char sink_display_name[256] = {0};
    get_device_name(state.source_device, source_display_name, sizeof(source_display_name));
    get_device_name(state.sink_device, sink_display_name, sizeof(sink_display_name));
    printf("MonoRoute Bridge\n");
    printf("  source: %s (%u channels, %.1f Hz)\n",
           source_display_name, state.source_channels, state.source_rate);
    printf("  routing: channels %u/%u -> mono\n", left_channel, right_channel);
    printf("  sink: %s (1 channel, %.1f Hz)\n",
           sink_display_name, sink_rate);
    printf("  Ctrl-C stops the bridge.\n");
    fflush(stdout);

    signal(SIGINT, handle_signal);
    signal(SIGTERM, handle_signal);

    if (!check_status(AudioOutputUnitStart(state.input_unit),
                      "start input capture")) {
        cleanup(&state);
        return 1;
    }
    usleep(100000);
    if (!check_status(AudioOutputUnitStart(state.output_unit),
                      "start MonoRoute sink")) {
        cleanup(&state);
        return 1;
    }

    uint64_t previous_captured = 0;
    uint64_t previous_rendered = 0;
    while (g_running) {
        sleep(5);
        if (expected_parent_pid > 1 && getppid() != expected_parent_pid) {
            fprintf(stderr,
                    "MonoRoute Bridge: parent process exited; stopping\n");
            break;
        }
        uint64_t captured =
            atomic_load_explicit(&state.captured_frames, memory_order_relaxed);
        uint64_t rendered =
            atomic_load_explicit(&state.rendered_frames, memory_order_relaxed);
        uint64_t write =
            atomic_load_explicit(&state.write_index, memory_order_acquire);
        uint64_t read =
            atomic_load_explicit(&state.read_index, memory_order_acquire);
        fprintf(stderr,
                "MonoRoute Bridge: active, capture %.0f fps, render %.0f fps, "
                "buffer %llu, underflows %llu, overflows %llu, input errors %llu\n",
                (double)(captured - previous_captured) / 5.0,
                (double)(rendered - previous_rendered) / 5.0,
                (unsigned long long)(write - read),
                (unsigned long long)atomic_load_explicit(
                    &state.underflows, memory_order_relaxed),
                (unsigned long long)atomic_load_explicit(
                    &state.overflows, memory_order_relaxed),
                (unsigned long long)atomic_load_explicit(
                    &state.input_errors, memory_order_relaxed));
        previous_captured = captured;
        previous_rendered = rendered;
    }

    cleanup(&state);
    fprintf(stderr, "MonoRoute Bridge: stopped\n");
    return 0;
}
