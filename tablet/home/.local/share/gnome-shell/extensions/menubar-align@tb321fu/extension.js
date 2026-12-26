// menubar-align@tb321fu: place the menus of the top bar's left side like macOS.
//
// GNOME positions a panel menu around the centre of its button, and when the button is near the screen
// edge it moves the menu so its rounded corner lines up with that centre. With the WhiteSur theme the menu
// of the logo button therefore starts about 33 px to the right of the button and a few px below the bar.
//
// This extension changes only menus whose button sits in the left box of the top bar (the logo menu and the
// Global Menu's File/Edit/View...): the visible menu starts at the button's left edge and directly under the
// bar. Menus in the centre and right boxes (clock, Quick Settings) keep GNOME's placement.

import St from 'gi://St';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as BoxPointer from 'resource:///org/gnome/shell/ui/boxpointer.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

function isInLeftBox(actor) {
    const leftBox = Main.panel?._leftBox;
    for (let a = actor; a; a = a.get_parent()) {
        if (a === leftBox)
            return true;
    }
    return false;
}

// Distance on one side between the BoxPointer's allocation and the visible menu (.popup-menu-content).
// It follows BoxPointer.vfunc_allocate: own border and padding, -arrow-border-width (and -arrow-rise at the
// top), the bin's border and padding, then the CSS margin of the menu box.
function insetOf(boxPointer, side) {
    const node = boxPointer.get_theme_node();
    const binNode = boxPointer.bin.get_theme_node();
    const child = boxPointer.bin.get_child();
    let inset = node.get_border_width(side) + node.get_padding(side) +
        node.get_length('-arrow-border-width') +
        binNode.get_border_width(side) + binNode.get_padding(side);
    if (side === St.Side.TOP)
        inset += node.get_length('-arrow-rise');
    if (child) {
        inset += {
            [St.Side.LEFT]: child.margin_left,
            [St.Side.RIGHT]: child.margin_right,
            [St.Side.TOP]: child.margin_top,
        }[side];
    }
    return inset;
}

export default class MenubarAlignExtension extends Extension {
    enable() {
        const watched = this._watched = new Map();
        const originalReposition = this._originalReposition = BoxPointer.BoxPointer.prototype._reposition;
        let warned = false;

        BoxPointer.BoxPointer.prototype._reposition = function (allocationBox) {
            originalReposition.call(this, allocationBox);
            try {
                alignUnderButton(this, allocationBox);
            } catch (e) {
                if (!warned)
                    console.warn(`menubar-align: ${e}`);
                warned = true;
            }
        };

        function alignUnderButton(boxPointer, allocationBox) {
            const source = boxPointer._sourceActor;
            if (boxPointer._arrowSide !== St.Side.TOP || !source ||
                !boxPointer.has_style_class_name('panel-menu') || !isInLeftBox(source))
                return;

            // Global Menu shifts its menus with translation_x. Allocate again when that changes, and take it
            // out below, so the menu still ends up at the button's left edge.
            if (!watched.has(boxPointer)) {
                const ids = [
                    boxPointer.connect('notify::translation-x', () => boxPointer.queue_relayout()),
                    boxPointer.connect('destroy', () => watched.delete(boxPointer)),
                ];
                watched.set(boxPointer, ids);
            }

            const left = insetOf(boxPointer, St.Side.LEFT);
            const right = insetOf(boxPointer, St.Side.RIGHT);
            const top = insetOf(boxPointer, St.Side.TOP);
            const visibleWidth = allocationBox.get_width() - left - right;

            const monitorIndex = Main.layoutManager.findIndexForActor(source);
            const workarea = Main.layoutManager.getWorkAreaForMonitor(monitorIndex);
            const sourceExtents = source.get_transformed_extents();
            const panelBottom = Main.panel.get_transformed_extents().get_bottom_right().y;

            let menuX = sourceExtents.get_top_left().x;
            menuX = Math.min(menuX, workarea.x + workarea.width - visibleWidth);
            menuX = Math.max(menuX, workarea.x);
            const menuY = Math.max(panelBottom, sourceExtents.get_bottom_right().y);

            const stageX = menuX - left - boxPointer.translation_x;
            const stageY = menuY - top;

            let parent = boxPointer.get_parent();
            let success = false, x, y;
            while (!success && parent) {
                [success, x, y] = parent.transform_stage_point(stageX, stageY);
                parent = parent.get_parent();
            }
            if (success)
                allocationBox.set_origin(Math.round(x), Math.round(y));
        }
    }

    disable() {
        BoxPointer.BoxPointer.prototype._reposition = this._originalReposition;
        for (const [boxPointer, ids] of this._watched) {
            ids.forEach(id => boxPointer.disconnect(id));
            boxPointer.queue_relayout();
        }
        this._watched = null;
        this._originalReposition = null;
    }
}
