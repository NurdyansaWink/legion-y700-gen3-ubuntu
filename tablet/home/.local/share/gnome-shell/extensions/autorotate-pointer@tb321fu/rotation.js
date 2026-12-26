// Part of autorotate-pointer@tb321fu: turns the built-in panel to follow the accelerometer while mutter
// does not, that is, while GNOME is not in touch mode. It uses only Gio and GLib, so it can also be tried
// outside GNOME Shell.

import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

Gio._promisify(Gio.DBusConnection.prototype, 'call');

const SENSOR = ['net.hadess.SensorProxy', '/net/hadess/SensorProxy', 'net.hadess.SensorProxy'];
const DISPLAY = ['org.gnome.Mutter.DisplayConfig', '/org/gnome/Mutter/DisplayConfig',
    'org.gnome.Mutter.DisplayConfig'];
const APPLY_TYPE = '(uua(iiduba(ssa{sv}))a{sv})';
const TEMPORARY = 1;  // the ApplyMonitorsConfig method of mutter's own rotation: not saved, no confirmation
const SETTLE_MS = 100;  // groups the burst of signals around a change, such as a mouse connecting
const MAX_APPLIES = 3;  // per orientation; more means that something else keeps setting another transform

// The logical transform (0, 1, 2, 3 = 0°, 90°, 180°, 270°) that mutter gives this panel for each
// accelerometer orientation in touch mode. Mutter turns left-up, bottom-up and right-up into 90°, 180° and
// 270°, then undoes the panel's DRM orientation "Right Side Up", which adds 90°. Checked on the TB321FU:
// right-up gives 0 (landscape), and when touch mode ends mutter falls back to 1 (portrait).
export const TRANSFORMS = {'normal': 1, 'left-up': 2, 'bottom-up': 3, 'right-up': 0};

function isCancelled(error) {
    return error instanceof GLib.Error && error.matches(Gio.IOErrorEnum, Gio.IOErrorEnum.CANCELLED);
}

function warn(error) {
    if (!isCancelled(error))
        console.warn(`autorotate-pointer: ${error.message}`);
}

export class PointerModeRotation {
    // monitorManager is a Meta.MonitorManager, or any object with a panel-orientation-managed property
    // and a monitors-changed signal. onAccelerometer is called when hasAccelerometer changes.
    constructor(monitorManager, onAccelerometer = () => {}) {
        this._monitorManager = monitorManager;
        this._onAccelerometer = onAccelerometer;
        this._settings = new Gio.Settings({schema_id: 'org.gnome.settings-daemon.peripherals.touchscreen'});
        this._cancellable = new Gio.Cancellable();
        this._connection = null;
        this._sensor = null;
        this._hasAccelerometer = false;
        this._active = false;
        this._claimed = false;
        this._timeoutId = 0;
        this._busy = false;
        this._again = false;
        this._applies = 0;
        this._handlers = [
            [monitorManager, monitorManager.connect('notify::panel-orientation-managed', () => this._update())],
            [monitorManager, monitorManager.connect('monitors-changed', () => this._queueSync())],
            [this._settings, this._settings.connect('changed::orientation-lock', () => this._update())],
        ];
        this._connectSensor();
    }

    get hasAccelerometer() {
        return this._hasAccelerometer;
    }

    destroy() {
        this._cancellable.cancel();
        this._handlers.forEach(([object, id]) => object.disconnect(id));
        this._handlers = [];
        if (this._timeoutId)
            GLib.source_remove(this._timeoutId);
        this._timeoutId = 0;
        this._sensor = null;
        // Closing our own connection also ends our claim on the accelerometer.
        this._connection?.close(null, null);
        this._connection = null;
    }

    _connectSensor() {
        // A system bus connection of our own: mutter claims the accelerometer on GNOME Shell's shared
        // connection, and a release sent on that one would end mutter's claim as well.
        let address;
        try {
            address = Gio.dbus_address_get_for_bus_sync(Gio.BusType.SYSTEM, null);
        } catch (e) {
            warn(e);
            return;
        }
        Gio.DBusConnection.new_for_address(address,
            Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,
            null, this._cancellable, (_source, result) => {
                let connection;
                try {
                    connection = Gio.DBusConnection.new_for_address_finish(result);
                } catch (e) {
                    warn(e);
                    return;
                }
                if (this._cancellable.is_cancelled()) {
                    connection.close(null, null);
                    return;
                }
                this._connection = connection;
                Gio.DBusProxy.new(connection, Gio.DBusProxyFlags.NONE, null, ...SENSOR, this._cancellable,
                    (_proxy, proxyResult) => this._sensorReady(proxyResult));
            });
    }

    _sensorReady(result) {
        let sensor;
        try {
            sensor = Gio.DBusProxy.new_finish(result);
        } catch (e) {
            warn(e);
            return;
        }
        if (this._cancellable.is_cancelled())
            return;
        this._sensor = sensor;
        this._handlers.push(
            [sensor, sensor.connect('g-properties-changed', (_sensor, changed) => {
                if ('AccelerometerOrientation' in changed.deepUnpack())
                    this._applies = 0;
                this._sensorChanged();
            })],
            [sensor, sensor.connect('notify::g-name-owner', () => {
                this._claimed = false;  // a restarted iio-sensor-proxy has no claims
                this._sensorChanged();
            })]);
        this._sensorChanged();
    }

    _sensorChanged() {
        const hasAccelerometer = !!this._sensor?.get_cached_property('HasAccelerometer')?.unpack();
        if (hasAccelerometer !== this._hasAccelerometer) {
            this._hasAccelerometer = hasAccelerometer;
            this._onAccelerometer();
        }
        this._update();
    }

    // Follows the sensor only while mutter does not and Auto Rotate is on.
    _update() {
        const active = this._hasAccelerometer && !!this._sensor?.g_name_owner &&
            !this._monitorManager.panel_orientation_managed &&
            !this._settings.get_boolean('orientation-lock');
        if (active && !this._active)
            this._applies = 0;
        this._active = active;

        if (active && !this._claimed) {
            this._claimed = true;
            this._sensor.call('ClaimAccelerometer', null, Gio.DBusCallFlags.NONE, -1, this._cancellable,
                (sensor, result) => {
                    try {
                        sensor.call_finish(result);
                    } catch (e) {
                        if (isCancelled(e))
                            return;
                        this._claimed = false;
                        warn(e);
                    }
                    this._queueSync();
                });
        } else if (!active && this._claimed) {
            this._claimed = false;
            this._sensor?.call('ReleaseAccelerometer', null, Gio.DBusCallFlags.NONE, -1, null, null);
        }
        this._queueSync();
    }

    _queueSync() {
        if (!this._active || this._timeoutId)
            return;
        this._timeoutId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, SETTLE_MS, () => {
            this._timeoutId = 0;
            this._sync().catch(warn);
            return GLib.SOURCE_REMOVE;
        });
    }

    async _sync() {
        if (this._busy) {
            this._again = true;
            return;
        }
        this._busy = true;
        try {
            await this._rotate();
        } finally {
            this._busy = false;
            if (this._again) {
                this._again = false;
                this._queueSync();
            }
        }
    }

    // Gives the built-in panel the transform for the current orientation, when it is the only screen.
    async _rotate() {
        const orientation = this._sensor?.get_cached_property('AccelerometerOrientation')?.unpack();
        const transform = TRANSFORMS[orientation];
        if (!this._active || transform === undefined)
            return;  // 'undefined': lying flat, or not known yet

        const reply = await Gio.DBus.session.call(...DISPLAY, 'GetCurrentState', null, null,
            Gio.DBusCallFlags.NONE, -1, this._cancellable);
        const [serial, monitors, logicalMonitors, properties] = reply.recursiveUnpack();
        const builtin = monitors.find(([, , props]) => props['is-builtin']);
        if (!builtin || logicalMonitors.length !== 1)
            return;  // no panel, or an external screen as well: leave that layout to the user
        const [[connector], modes, monitorProps] = builtin;
        const [x, y, scale, current, , specs] = logicalMonitors[0];
        const mode = modes.find(([, , , , , , props]) => props['is-current']);
        if (current === transform || !mode || specs.length !== 1 || specs[0][0] !== connector)
            return;
        if (++this._applies > MAX_APPLIES) {
            if (this._applies === MAX_APPLIES + 1)
                console.warn(`autorotate-pointer: transform ${current} keeps coming back; waiting for the next orientation change`);
            return;
        }

        // Keep the panel's other settings as they are.
        const props = {};
        if ('color-mode' in monitorProps)
            props['color-mode'] = new GLib.Variant('u', monitorProps['color-mode']);
        if ('rgb-range' in monitorProps)
            props['rgb-range'] = new GLib.Variant('u', monitorProps['rgb-range']);
        if ('is-underscanning' in monitorProps)
            props['enable_underscanning'] = new GLib.Variant('b', monitorProps['is-underscanning']);
        const layout = {};
        if (properties['supports-changing-layout-mode'])
            layout['layout-mode'] = new GLib.Variant('u', properties['layout-mode']);

        console.log(`autorotate-pointer: ${orientation}, transform ${current} -> ${transform}`);
        await Gio.DBus.session.call(...DISPLAY, 'ApplyMonitorsConfig',
            new GLib.Variant(APPLY_TYPE, [serial, TEMPORARY,
                [[x, y, scale, transform, true, [[connector, mode[0], props]]]], layout]),
            null, Gio.DBusCallFlags.NONE, -1, this._cancellable);
    }
}
