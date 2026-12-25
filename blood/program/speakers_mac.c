// A Mac's sound output: Core Audio's default output unit, which follows the system's choice of
// device and turns 48 kHz stereo into what that device plays. It asks for samples on a thread of its
// own, so they wait for it in a ring that one thread fills and it alone empties.
#include <AudioToolbox/AudioToolbox.h>
#include <mach/mach_time.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { CHANNELS = 2, RATE = 48000 };

typedef struct Speakers {
    AudioUnit unit;
    uint64_t room;
    float *ring;
    // Frames handed over and frames taken since the last reset.
    _Atomic uint64_t written, taken;
    // The last piece taken: its first frame, and when that is heard. `turn` is odd while they change.
    _Atomic uint64_t turn, first, heard_at;
    // When the device last asked.
    _Atomic uint64_t asked_at;
    double ticks_a_second;
} Speakers;

static OSStatus fill(void *of, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *out) {
    (void)flags;
    (void)bus;
    Speakers *s = of;
    float *to = out->mBuffers[0].mData;
    uint64_t taken = atomic_load_explicit(&s->taken, memory_order_relaxed);
    uint64_t ready = atomic_load_explicit(&s->written, memory_order_acquire) - taken;
    uint64_t count = ready < frames ? ready : frames;
    for (uint64_t i = 0; i < count; i++) {
        const float *from = s->ring + (taken + i) % s->room * CHANNELS;
        to[i * CHANNELS] = from[0];
        to[i * CHANNELS + 1] = from[1];
    }
    memset(to + count * CHANNELS, 0, (frames - count) * CHANNELS * sizeof(float));
    uint64_t now = mach_absolute_time();
    atomic_fetch_add(&s->turn, 1);
    atomic_store(&s->first, taken);
    atomic_store(&s->heard_at, time->mFlags & kAudioTimeStampHostTimeValid ? time->mHostTime : now);
    atomic_store(&s->taken, taken + count);
    atomic_fetch_add(&s->turn, 1);
    atomic_store(&s->asked_at, now);
    return noErr;
}

void sp_speakers_close(uint64_t handle) {
    Speakers *s = (Speakers *)handle;
    if (!s) return;
    if (s->unit) {
        AudioOutputUnitStop(s->unit);
        AudioUnitUninitialize(s->unit);
        AudioComponentInstanceDispose(s->unit);
    }
    free(s->ring);
    free(s);
}

// Opens the output with room for `room` frames, or gives 0 when the computer has none.
uint64_t sp_speakers_open(uint64_t room) {
    AudioObjectPropertyAddress asked = {kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, 0};
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof device;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &asked, 0, NULL, &size, &device) != noErr || device == kAudioObjectUnknown) return 0;
    AudioComponentDescription wanted = {kAudioUnitType_Output, kAudioUnitSubType_DefaultOutput, kAudioUnitManufacturer_Apple, 0, 0};
    AudioComponent component = AudioComponentFindNext(NULL, &wanted);
    if (!component) return 0;
    Speakers *s = calloc(1, sizeof *s);
    if (!s) return 0;
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    s->ticks_a_second = 1e9 * base.denom / base.numer;
    s->room = room;
    s->ring = calloc(room * CHANNELS, sizeof(float));
    atomic_store(&s->asked_at, mach_absolute_time());
    AudioStreamBasicDescription format = {
        .mSampleRate = RATE,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = CHANNELS * sizeof(float),
        .mFramesPerPacket = 1,
        .mBytesPerFrame = CHANNELS * sizeof(float),
        .mChannelsPerFrame = CHANNELS,
        .mBitsPerChannel = 8 * sizeof(float),
    };
    AURenderCallbackStruct callback = {fill, s};
    if (!s->ring || AudioComponentInstanceNew(component, &s->unit) != noErr
        || AudioUnitSetProperty(s->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, sizeof format) != noErr
        || AudioUnitSetProperty(s->unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, sizeof callback) != noErr
        || AudioUnitInitialize(s->unit) != noErr || AudioOutputUnitStart(s->unit) != noErr) {
        sp_speakers_close((uint64_t)s);
        return 0;
    }
    return (uint64_t)s;
}

// Frames that can be written now.
uint64_t sp_speakers_free(uint64_t handle) {
    Speakers *s = (Speakers *)handle;
    return s->room - (atomic_load(&s->written) - atomic_load(&s->taken));
}

// Queues `frames` stereo frames, no more than are free.
void sp_speakers_write(uint64_t handle, const float *samples, uint64_t frames) {
    Speakers *s = (Speakers *)handle;
    uint64_t written = atomic_load_explicit(&s->written, memory_order_relaxed);
    for (uint64_t i = 0; i < frames; i++) memcpy(s->ring + (written + i) % s->room * CHANNELS, samples + i * CHANNELS, CHANNELS * sizeof(float));
    atomic_store_explicit(&s->written, written + frames, memory_order_release);
}

// Frames heard since the last reset, or -1 once the device has asked for nothing for a second, as
// when the last one is unplugged.
int64_t sp_speakers_heard(uint64_t handle) {
    Speakers *s = (Speakers *)handle;
    uint64_t turn, first, taken, heard_at;
    do {
        turn = atomic_load(&s->turn);
        first = atomic_load(&s->first);
        taken = atomic_load(&s->taken);
        heard_at = atomic_load(&s->heard_at);
    } while (turn % 2 || turn != atomic_load(&s->turn));
    uint64_t asked_at = atomic_load(&s->asked_at), now = mach_absolute_time();
    if (now > asked_at && (double)(now - asked_at) > s->ticks_a_second) return -1;
    // The piece is handed over a little before it is heard.
    double since = ((double)now - (double)heard_at) / s->ticks_a_second * RATE;
    double heard = (double)first + since;
    return heard < 0 ? 0 : heard > (double)taken ? (int64_t)taken : (int64_t)heard;
}

// Drops what waits. The unit goes on in silence, ready to play again at once.
void sp_speakers_reset(uint64_t handle) {
    Speakers *s = (Speakers *)handle;
    // Stopping waits for the audio thread to be done.
    AudioOutputUnitStop(s->unit);
    atomic_store(&s->written, 0);
    atomic_store(&s->taken, 0);
    atomic_store(&s->first, 0);
    atomic_store(&s->heard_at, 0);
    atomic_store(&s->asked_at, mach_absolute_time());
    AudioOutputUnitStart(s->unit);
}
