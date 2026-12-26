// OSK iPad Width: GNOME keeps the on-screen keyboard keys near square (AspectContainer in ui/keyboard.js),
// which leaves the keyboard about half as wide as a landscape tablet screen. This stretches it to the full
// width and, in landscape, makes it a little taller than GNOME's 1/3 of the screen.
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as KeyboardUI from 'resource:///org/gnome/shell/ui/keyboard.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const LANDSCAPE_HEIGHT = 0.36;  // share of the screen height in landscape (GNOME: 1/3)
const WIDE_RATIO = 1000;        // wider than any screen, so the aspect container never narrows the keys

function widen(keyboard) {
    const container = keyboard._aspectContainer;
    if (!container)
        return;
    container._ratio = WIDE_RATIO;
    container.queue_relayout();
}

function resize(keyboard) {
    const monitor = Main.layoutManager.keyboardMonitor;
    if (!monitor || monitor.width <= monitor.height)
        return;
    const [minHeight] = keyboard.get_preferred_height(-1);
    keyboard.height = Math.clamp(monitor.height * LANDSCAPE_HEIGHT, minHeight, monitor.height / 2);
}

export default class OskIpadWidth extends Extension {
    enable() {
        const proto = KeyboardUI.Keyboard.prototype;
        this._origSetActiveLevel = proto._setActiveLevel;
        this._origRelayout = proto._relayout;
        const origSetActiveLevel = this._origSetActiveLevel;
        const origRelayout = this._origRelayout;

        proto._setActiveLevel = function (...args) {
            origSetActiveLevel.apply(this, args);
            widen(this);
        };
        proto._relayout = function (...args) {
            origRelayout.apply(this, args);
            resize(this);
            widen(this);
        };

        const keyboard = Main.keyboard.keyboardActor;
        if (keyboard) {
            keyboard._relayout();
            widen(keyboard);
        }
    }

    disable() {
        const proto = KeyboardUI.Keyboard.prototype;
        proto._setActiveLevel = this._origSetActiveLevel;
        proto._relayout = this._origRelayout;
        this._origSetActiveLevel = null;
        this._origRelayout = null;

        const keyboard = Main.keyboard.keyboardActor;
        if (keyboard) {
            keyboard._relayout();
            if (keyboard._currentPage)
                keyboard._aspectContainer.setRatio(...keyboard._currentPage.getRatio());
        }
    }
}
