// osk-voice@tb321fu: a microphone key on GNOME's on-screen keyboard for offline voice typing in Indonesian.
//
// Tap the key and speak, tap it again to stop (it also stops by itself after 60 s). The clip is recorded
// with pw-record to the user's runtime directory, turned into text by ~/.local/bin/tb321fu-voice-transcribe
// (whisper.cpp, model small-q5_1, language id) and typed into the focused field. Nothing runs while the key
// is not in use, and the audio stays on the tablet; the clip is deleted afterwards.
//
// The key sits right of the emoji key and takes its width from the space bar, so the rows keep their length.
// It is left out on password fields and on layouts without an emoji key (numbers, e-mail, URL).

import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as KeyboardUI from 'resource:///org/gnome/shell/ui/keyboard.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

Gio._promisify(Gio.Subprocess.prototype, 'wait_async');
Gio._promisify(Gio.Subprocess.prototype, 'communicate_utf8_async');

const ACTION = 'tb321fu-voice';
const ICONS = {
    idle: 'audio-input-microphone-symbolic',
    recording: 'media-record-symbolic',
    transcribing: 'content-loading-symbolic',
};
const MAX_SECONDS = 60;
const SIGINT = 2;

class VoiceTyping {
    constructor() {
        this._state = 'idle';
        this._keys = new Set();
        this._recorder = null;
        this._transcriber = null;
        this._timeoutId = 0;
        this._keyboard = null;
        this._clip = GLib.build_filenamev([GLib.get_user_runtime_dir(), 'tb321fu-voice.wav']);
        this._command = GLib.build_filenamev(
            [GLib.get_home_dir(), '.local', 'bin', 'tb321fu-voice-transcribe']);
    }

    addKey(key) {
        this._keys.add(key);
        key.connect('destroy', () => this._keys.delete(key));
        this._syncKey(key);
    }

    toggle(keyboard) {
        if (this._state === 'idle')
            this._start(keyboard);
        else if (this._state === 'recording')
            this._finish().catch(e => this._report(e.message));
    }

    destroy() {
        this._clearTimeout();
        this._recorder?.force_exit();
        this._transcriber?.force_exit();
        this._recorder = null;
        this._transcriber = null;
        this._keyboard = null;
        this._deleteClip();
        this._setState('idle');
        this._keys.clear();
    }

    _start(keyboard) {
        this._keyboard = keyboard;
        let recorder;
        try {
            recorder = Gio.Subprocess.new(
                ['pw-record', '--rate', '16000', '--channels', '1', '--format', 's16', this._clip],
                Gio.SubprocessFlags.STDOUT_SILENCE | Gio.SubprocessFlags.STDERR_SILENCE);
        } catch (e) {
            this._report(`pw-record: ${e.message}`);
            return;
        }
        this._recorder = recorder;
        recorder.wait_async(null).then(() => {
            if (this._recorder !== recorder)
                return;
            // pw-record ended before the key was tapped again
            this._recorder = null;
            this._clearTimeout();
            this._setState('idle');
            this._report('Perekaman berhenti sendiri. Mikrofon tidak tersedia?');
        }).catch(() => {});

        this._timeoutId = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, MAX_SECONDS, () => {
            this._timeoutId = 0;
            this._finish().catch(e => this._report(e.message));
            return GLib.SOURCE_REMOVE;
        });
        this._setState('recording');
    }

    async _finish() {
        this._clearTimeout();
        const recorder = this._recorder;
        if (!recorder)
            return;
        this._recorder = null;
        this._setState('transcribing');
        recorder.send_signal(SIGINT);  // pw-record closes the WAV file properly on SIGINT
        await recorder.wait_async(null);
        if (this._state !== 'transcribing')
            return;  // the extension was disabled meanwhile

        let transcriber = null;
        try {
            transcriber = Gio.Subprocess.new([this._command, this._clip],
                Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE);
            this._transcriber = transcriber;
            const [stdout, stderr] = await transcriber.communicate_utf8_async(null, null);
            if (this._transcriber !== transcriber)
                return;  // the extension was disabled meanwhile
            console.log(`osk-voice: ${stderr.trim().replace(/\n/g, '; ')}`);
            if (!transcriber.get_successful())
                throw new Error(stderr.trim().split('\n').pop() || 'Transkripsi gagal.');
            const text = stdout.trim();
            if (text)
                await this._keyboard?._keyboardController.commit(`${text} `);
        } finally {
            if (transcriber === null || this._transcriber === transcriber) {
                this._transcriber = null;
                this._deleteClip();
                this._setState('idle');
            }
        }
    }

    _setState(state) {
        this._state = state;
        this._keys.forEach(key => this._syncKey(key));
    }

    _syncKey(key) {
        key.iconName = ICONS[this._state];
        for (const state of ['recording', 'transcribing']) {
            if (state === this._state)
                key.keyButton.add_style_class_name(`tb321fu-voice-${state}`);
            else
                key.keyButton.remove_style_class_name(`tb321fu-voice-${state}`);
        }
    }

    _clearTimeout() {
        if (this._timeoutId) {
            GLib.source_remove(this._timeoutId);
            this._timeoutId = 0;
        }
    }

    _deleteClip() {
        try {
            Gio.File.new_for_path(this._clip).delete(null);
        } catch {
            // no clip left over
        }
    }

    _report(message) {
        Main.notify('Input suara', message);
    }
}

// The row's key definitions with the microphone key added after the emoji key, or the row unchanged.
function withVoiceKey(keys, purpose) {
    if (purpose === Clutter.InputContentPurpose.PASSWORD)
        return keys;
    const emojiIndex = keys.findIndex(key => key.action === 'emoji');
    const spaceIndex = keys.findIndex(key => key.strings?.[0] === ' ');
    if (emojiIndex < 0 || spaceIndex < 0)
        return keys;
    const width = keys[emojiIndex].width ?? 1;
    const spaceWidth = keys[spaceIndex].width ?? 1;
    if (spaceWidth - width < 2)
        return keys;

    const row = [...keys];
    row[spaceIndex] = {...keys[spaceIndex], width: spaceWidth - width};
    row.splice(emojiIndex + 1, 0, {action: ACTION, iconName: ICONS.idle, width});
    return row;
}

export default class OskVoiceExtension extends Extension {
    enable() {
        const voice = this._voice = new VoiceTyping();
        const proto = KeyboardUI.Keyboard.prototype;
        const originalAddRowKeys = this._originalAddRowKeys = proto._addRowKeys;

        proto._addRowKeys = function (keys, layout, emojiVisible) {
            const row = emojiVisible ? withVoiceKey(keys, this._keyboardController?.purpose) : keys;
            if (row === keys)
                return originalAddRowKeys.call(this, keys, layout, emojiVisible);

            // Catch the microphone key as the original code appends it, to give it its action.
            const keyboard = this;
            const appendKey = Object.getPrototypeOf(layout).appendKey;
            layout.appendKey = function (button, ...rest) {
                if (button._icon?.icon_name === ICONS.idle) {
                    voice.addKey(button);
                    button.connect('released', () => voice.toggle(keyboard));
                }
                return appendKey.call(this, button, ...rest);
            };
            try {
                return originalAddRowKeys.call(this, row, layout, emojiVisible);
            } finally {
                delete layout.appendKey;
            }
        };

        Main.keyboard.keyboardActor?._updateKeys();
    }

    disable() {
        KeyboardUI.Keyboard.prototype._addRowKeys = this._originalAddRowKeys;
        this._originalAddRowKeys = null;
        this._voice.destroy();
        this._voice = null;
        Main.keyboard.keyboardActor?._updateKeys();
    }
}
