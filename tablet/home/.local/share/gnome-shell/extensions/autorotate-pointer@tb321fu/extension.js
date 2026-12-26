// autorotate-pointer@tb321fu: auto-rotation that keeps working while a Bluetooth keyboard or mouse is
// connected.
//
// GNOME rotates the screen from the accelerometer only in touch mode. A tablet without a tablet-mode
// switch, such as the TB321FU, leaves touch mode as soon as libinput sees any pointer device. The Gami
// keyboard counts too, because it has a horizontal scroll axis. Mutter then turns the panel to portrait,
// stops following the sensor, and Quick Settings hides "Auto Rotate".
//
// Outside touch mode this extension does what mutter would (rotation.js): it follows the accelerometer
// and turns the built-in panel the same way. It also keeps the "Auto Rotate" toggle, which still sets
// orientation-lock and so pauses both mutter and this extension. In touch mode it does nothing, so it
// never competes with mutter. It runs inside GNOME Shell and adds no process.

import * as SystemActions from 'resource:///org/gnome/shell/misc/systemActions.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

import {PointerModeRotation} from './rotation.js';

const LOCK_ORIENTATION = 'lock-orientation';  // SystemActions' id of the Auto Rotate action

export default class AutorotatePointerExtension extends Extension {
    enable() {
        const actions = SystemActions.getDefault();
        const rotation = this._rotation = new PointerModeRotation(global.backend.get_monitor_manager(),
            () => actions._updateOrientationLock());

        // GNOME offers the action (the Quick Settings toggle, "Lock Screen Rotation" in search) only while
        // mutter manages the orientation. Keep it whenever there is an accelerometer.
        actions._updateOrientationLock = function () {
            Object.getPrototypeOf(this)._updateOrientationLock.call(this);
            const action = this._actions.get(LOCK_ORIENTATION);
            if (action && !action.available && rotation.hasAccelerometer) {
                action.available = true;
                this.notify('can-lock-orientation');
            }
        };
        actions._updateOrientationLock();
    }

    disable() {
        const actions = SystemActions.getDefault();
        delete actions._updateOrientationLock;
        actions._updateOrientationLock();
        this._rotation.destroy();
        this._rotation = null;
    }
}
