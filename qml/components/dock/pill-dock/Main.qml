import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import Ryoku.Ui.Singletons
import shell.services
import shell.barkit as Style
import shell.modules.stage.frame
import stage

// A floating pill of app icons: a quiet dot for running apps, a larger icon and
// the name on hover. Clicking the focused app minimizes it, clicking again brings
// it back. Dragging an icon reorders the pins. Pins, size, edge and
// auto-hide are Ryoku's own dock settings.
Item {
    id: root

    required property var screen
    property bool surfaceVisible: true
    property bool stageEditing: false
    readonly property var surface: window

    readonly property string edge: Dock.resolvedEdge()
    readonly property bool horizontal: root.edge === "top" || root.edge === "bottom"
    readonly property real iconSize: Number(Dock.cfg("size", 52))
    readonly property real edgeGap: Number(Dock.cfg("edgeGap", 12))
    readonly property bool autohide: Dock.cfg("autohide", false)
    readonly property bool magnify: Dock.cfg("magnify", true)
    readonly property bool labels: Dock.cfg("labels", true)
    readonly property bool frost: Dock.cfg("frost", true)
    readonly property var pins: Dock.pinnedOrStarter()
    readonly property var apps: Dock.resolve(root.pins)

    readonly property string screenName: root.screen ? root.screen.name : ""
    readonly property real pad: 8
    readonly property real spacing: 8
    readonly property real depth: root.iconSize + root.pad * 2
    readonly property bool fullscreenHere: Wm.outputHasFullscreen(root.screenName)
    readonly property bool hovering: plateHover.hovered || peekHover.hovered
    readonly property bool revealed: root.stageEditing
        || ((!root.autohide || !Dock.anyFocused) && !root.fullscreenHere)
        || root.hovering
        || root.dragging
        || (Dock.menuOpen && Dock.menuScreen === root.screenName)

    // What the dock draws. Only a real change replaces it, and never during a drag,
    // so the icons keep their state while windows come and go.
    property var shown: []
    function syncShown() {
        if (!root.dragging && root.shown.join("\n") !== root.apps.join("\n"))
            root.shown = root.apps.slice();
    }
    onAppsChanged: root.syncShown()

    // Hold and drag. Pinned apps swap places; a running app that is not pinned
    // gets pinned where it is dropped among the pins.
    readonly property real step: root.iconSize + root.spacing
    property int dragFrom: -1
    property int dragTo: -1
    property real dragOffset: 0
    readonly property bool dragging: root.dragFrom >= 0

    function startDrag(index) {
        if (root.dragging)
            return;
        root.dragTo = index;
        root.dragOffset = 0;
        root.dragFrom = index;
    }
    function moveDrag(delta) {
        const from = root.dragFrom;
        const last = from < root.pins.length ? root.pins.length - 1 : from;
        root.dragOffset = Math.max(-from * root.step, Math.min((last - from) * root.step, delta));
        const slot = from + Math.round(root.dragOffset / root.step);
        root.dragTo = slot <= root.pins.length ? slot : from;
    }
    function endDrag(keep) {
        if (!root.dragging || settle.running)
            return;
        if (!keep)
            root.dragTo = root.dragFrom;
        settle.restart();
    }
    function commitDrag() {
        const from = root.dragFrom, to = root.dragTo;
        const id = root.shown[from];
        if (id !== undefined && to !== from) {
            const next = root.pins.filter(pin => pin !== id);
            next.splice(to, 0, id);
            Dock.setPinned(next);
        }
        root.dragFrom = -1;
        root.dragTo = -1;
        root.dragOffset = 0;
        root.syncShown();
    }
    NumberAnimation {
        id: settle
        target: root
        property: "dragOffset"
        to: (root.dragTo - root.dragFrom) * root.step
        duration: Tokens.snap
        easing.type: Tokens.ease
        onFinished: root.commitDrag()
    }

    // The visible part of each icon, by source: icon files come with very different
    // margins, so every icon is sized by what it shows instead of by its file.
    readonly property var wholeIcon: ({ x: 0, y: 0, width: 1, height: 1, square: false })
    property var shapes: ({})
    // written together after painting: callLater keeps only the last of equal calls
    readonly property var measured: ({})
    function keepShapes() {
        root.shapes = Object.assign({}, root.shapes, root.measured);
        for (const source in root.measured)
            delete root.measured[source];
    }
    Connections {
        target: Icons
        function onRevChanged() { root.shapes = {}; }
    }
    // data: RGBA pixels of an n x n drawing of the icon; null when it is empty
    function measure(data, n) {
        const solid = (x, y) => data[(y * n + x) * 4 + 3] > 127;
        let left = n, top = n, right = -1, bottom = -1, filled = 0;
        for (let y = 0; y < n; ++y)
            for (let x = 0; x < n; ++x)
                if (solid(x, y)) {
                    left = Math.min(left, x);
                    right = Math.max(right, x);
                    top = Math.min(top, y);
                    bottom = Math.max(bottom, y);
                    ++filled;
                }
        if (right < 0)
            return null;
        const w = right - left + 1, h = bottom - top + 1;
        // a full tile covers its box; a disc covers 79 % and a tile rounded as
        // far as ours about 96 %
        const square = Math.min(w, h) / Math.max(w, h) > 0.92 && filled / (w * h) > 0.93;
        return { x: left / n, y: top / n, width: w / n, height: h / n, square: square };
    }

    // click: focused single window -> minimize; minimized -> restore; else the
    // shared Dock behaviour (launch, focus, cycle)
    function clickApp(id) {
        const all = ToplevelManager.toplevels ? ToplevelManager.toplevels.values : [];
        const mine = [];
        for (let i = 0; i < all.length; ++i)
            if (all[i] && Dock.sameApp(all[i].appId, id))
                mine.push(all[i]);
        if (mine.length > 0) {
            const active = mine.find(t => t.activated);
            if (active && mine.length === 1) {
                active.minimized = true;
                return;
            }
            const mini = mine.find(t => t.minimized);
            if (!active && mini) {
                mini.minimized = false;
                mini.activate();
                return;
            }
        }
        Dock.activate(id);
    }

    width: 0
    height: 0

    function publishInset() {
        GlobalStates.setDockInset(root.screenName, root.stageEditing ? root.edge : "", root.depth + root.edgeGap);
    }
    onStageEditingChanged: root.publishInset()
    onEdgeChanged: root.publishInset()
    onDepthChanged: root.publishInset()
    Component.onCompleted: {
        root.syncShown();
        root.publishInset();
    }
    Component.onDestruction: GlobalStates.setDockInset(root.screenName, "", 0)

    PanelWindow {
        id: window

        screen: root.screen
        visible: root.surfaceVisible
        color: "transparent"
        WlrLayershell.namespace: "pill-dock"
        WlrLayershell.layer: root.stageEditing ? WlrLayer.Overlay : WlrLayer.Top
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: root.autohide ? 0 : root.depth + root.edgeGap
        anchors {
            left: root.horizontal || root.edge === "left"
            right: root.horizontal || root.edge === "right"
            top: !root.horizontal || root.edge === "top"
            bottom: !root.horizontal || root.edge === "bottom"
        }
        // room for the magnified icons and the name tag
        implicitHeight: root.horizontal ? frame.extent + 40 : 0
        implicitWidth: root.horizontal ? 0 : frame.extent + 40

        readonly property rect plateRect: frame.maskRect(plate.x, plate.y - 34, plate.width, plate.height + 34)
        readonly property rect peekRect: frame.maskRect(peek.x, peek.y, peek.width, peek.height)
        mask: Region {
            Region {
                x: Math.round(window.plateRect.x)
                y: Math.round(window.plateRect.y)
                width: Math.round(window.plateRect.width)
                height: Math.round(window.plateRect.height)
            }
            Region {
                x: Math.round(window.peekRect.x)
                y: Math.round(window.peekRect.y)
                width: Math.round(window.peekRect.width)
                height: Math.round(window.peekRect.height)
            }
        }

        StageFramedLayer {
            id: frame
            screenName: root.screenName
            edge: root.edge
            restThickness: root.depth + root.edgeGap + 40
            screenWidth: root.screen?.width ?? 1920
            screenHeight: root.screen?.height ?? 1080
            originX: window.anchors.left ? 0 : screenWidth - window.width
            originY: window.anchors.top ? 0 : screenHeight - window.height

            Style.StyleRect {
                id: plate

                readonly property real away: root.revealed ? 0 : root.depth + root.edgeGap
                width: root.horizontal ? row.implicitWidth + root.pad * 2 : root.depth
                height: root.horizontal ? root.depth : row.implicitHeight + root.pad * 2
                x: root.horizontal ? Math.round((parent.width - width) / 2)
                    : root.edge === "left" ? root.edgeGap - away : parent.width - width - root.edgeGap + away
                y: !root.horizontal ? Math.round((parent.height - height) / 2)
                    : root.edge === "top" ? root.edgeGap - away : parent.height - height - root.edgeGap + away
                radius: Theme.designRadius(Math.min(width, height) / 2, Theme.cuts.small)
                color: Qt.rgba(Theme.surfaceContainerLow.r, Theme.surfaceContainerLow.g, Theme.surfaceContainerLow.b, root.frost ? 0.72 : 0.96)
                border.width: 1
                border.color: Qt.rgba(Theme.outlineVariant.r, Theme.outlineVariant.g, Theme.outlineVariant.b, 0.55)

                Behavior on x { NumberAnimation { duration: Tokens.move; easing.type: Tokens.ease } }
                Behavior on y { NumberAnimation { duration: Tokens.move; easing.type: Tokens.ease } }
                Behavior on width { NumberAnimation { duration: Tokens.move; easing.type: Tokens.ease } }

                HoverHandler { id: plateHover }

                Grid {
                    id: row
                    anchors.centerIn: parent
                    columns: root.horizontal ? Math.max(1, root.shown.length) : 1
                    spacing: root.spacing

                    Repeater {
                        model: root.shown

                        delegate: Item {
                            id: app
                            required property string modelData
                            required property int index
                            readonly property int count: Dock.countFor(app.modelData)
                            readonly property bool pinned: root.pins.includes(app.modelData)
                            readonly property bool focusedApp: Dock.activeClass === app.modelData

                            readonly property bool lifted: root.dragFrom === app.index
                            readonly property bool pointed: tapHover.hovered && !root.dragging
                            // the others make room for the one being dragged
                            property real shift: !root.dragging || app.lifted ? 0
                                : app.index > root.dragFrom && app.index <= root.dragTo ? -root.step
                                : app.index < root.dragFrom && app.index >= root.dragTo ? root.step : 0
                            Behavior on shift {
                                enabled: root.dragging
                                NumberAnimation { duration: Tokens.snap; easing.type: Tokens.ease }
                            }
                            readonly property real travel: app.lifted ? root.dragOffset : app.shift

                            width: root.iconSize
                            height: root.iconSize
                            z: app.lifted ? 3 : app.pointed ? 2 : 1
                            transform: Translate {
                                x: root.horizontal ? app.travel : 0
                                y: root.horizontal ? 0 : app.travel
                            }

                            Item {
                                id: iconBox
                                anchors.fill: parent
                                transformOrigin: root.edge === "top" ? Item.Top
                                    : root.edge === "left" ? Item.Left
                                    : root.edge === "right" ? Item.Right : Item.Bottom
                                scale: app.lifted || (root.magnify && app.pointed) ? 1.18 : 1.0
                                Behavior on scale { NumberAnimation { duration: Tokens.snap; easing.type: Tokens.ease } }

                                readonly property string source: Dock.iconFor(app.modelData) || Icons.path("application-x-executable")
                                readonly property var shape: root.shapes[iconBox.source] ?? root.wholeIcon
                                // a full tile looks bigger than a round or open shape
                                readonly property real face: (root.iconSize - 6) * (iconBox.shape.square ? 0.96 : 1)
                                readonly property real side: iconBox.face
                                    / Math.max(0.4, iconBox.shape.width, iconBox.shape.height)

                                ClippingRectangle {
                                    anchors.centerIn: parent
                                    width: iconBox.side * iconBox.shape.width
                                    height: iconBox.side * iconBox.shape.height
                                    radius: iconBox.shape.square ? width * 0.225 : 0
                                    color: "transparent"

                                    IconImage {
                                        x: -iconBox.side * iconBox.shape.x
                                        y: -iconBox.side * iconBox.shape.y
                                        width: iconBox.side
                                        height: width
                                        source: iconBox.source
                                    }
                                }

                                // draws the icon once, unseen, to measure it
                                Loader {
                                    active: root.shapes[iconBox.source] === undefined
                                    sourceComponent: Canvas {
                                        id: probe
                                        readonly property int n: 64
                                        width: probe.n
                                        height: probe.n
                                        opacity: 0
                                        property int tries: 0
                                        onPaint: {
                                            if (picture.status !== Image.Ready)
                                                return;
                                            const ctx = probe.getContext("2d");
                                            ctx.clearRect(0, 0, probe.n, probe.n);
                                            ctx.drawImage(picture, 0, 0, probe.n, probe.n);
                                            const shape = root.measure(ctx.getImageData(0, 0, probe.n, probe.n).data, probe.n);
                                            // the canvas fetches its own copy of the picture, so the
                                            // first drawings can come out empty
                                            if (shape === null && ++probe.tries < 20) {
                                                again.restart();
                                                return;
                                            }
                                            root.measured[iconBox.source] = shape ?? root.wholeIcon;
                                            Qt.callLater(root.keepShapes);
                                        }
                                        Timer {
                                            id: again
                                            interval: 60
                                            onTriggered: probe.requestPaint()
                                        }
                                        Image {
                                            id: picture
                                            visible: false
                                            source: iconBox.source
                                            sourceSize: Qt.size(probe.n, probe.n)
                                            onStatusChanged: if (picture.status === Image.Ready) probe.requestPaint()
                                        }
                                    }
                                }
                            }

                            // running: one quiet dot toward the edge
                            Rectangle {
                                visible: app.count > 0
                                width: 4; height: 4
                                radius: Theme.designRadius(2, 0)
                                color: app.focusedApp ? Theme.onSurface : Qt.rgba(Theme.onSurface.r, Theme.onSurface.g, Theme.onSurface.b, 0.45)
                                x: root.horizontal ? (parent.width - width) / 2
                                    : root.edge === "left" ? -6 : parent.width + 2
                                y: !root.horizontal ? (parent.height - height) / 2
                                    : root.edge === "top" ? -6 : parent.height + 3
                            }

                            // name tag on hover
                            Style.StyleRect {
                                visible: root.labels && app.pointed && root.horizontal
                                readonly property string label: Dock.entryFor(app.modelData)?.name || app.modelData
                                width: tag.implicitWidth + 16
                                height: tag.implicitHeight + 8
                                radius: Theme.designRadius(height / 2, Theme.cuts.small)
                                x: (parent.width - width) / 2
                                y: root.edge === "top" ? parent.height + 14 : -height - 14
                                color: Qt.rgba(Theme.surfaceContainerLow.r, Theme.surfaceContainerLow.g, Theme.surfaceContainerLow.b, 0.92)
                                border.width: 1
                                border.color: Qt.rgba(Theme.outlineVariant.r, Theme.outlineVariant.g, Theme.outlineVariant.b, 0.55)
                                Text {
                                    id: tag
                                    anchors.centerIn: parent
                                    text: parent.label
                                    color: Theme.onSurface
                                    font.family: Tokens.ui
                                    font.pixelSize: 12
                                }
                            }

                            HoverHandler { id: tapHover }

                            MouseArea {
                                id: press
                                // stays in place while the icon travels
                                x: root.horizontal ? -app.travel : 0
                                y: root.horizontal ? 0 : -app.travel
                                width: parent.width
                                height: parent.height
                                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                cursorShape: app.lifted ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                                pressAndHoldInterval: 300
                                preventStealing: true
                                property real grabbed: 0
                                function along(mouse) {
                                    const at = press.mapToItem(row, mouse.x, mouse.y);
                                    return root.horizontal ? at.x : at.y;
                                }
                                property bool dragged: false
                                function lift() {
                                    if (root.dragging)
                                        return;
                                    press.dragged = true;
                                    root.startDrag(app.index);
                                }
                                onPressed: mouse => {
                                    press.dragged = false;
                                    press.grabbed = press.along(mouse);
                                }
                                onPressAndHold: mouse => {
                                    if (mouse.button === Qt.LeftButton)
                                        press.lift();
                                }
                                // a hand rarely holds still, so pulling lifts the icon too
                                onPositionChanged: mouse => {
                                    const pulled = press.along(mouse) - press.grabbed;
                                    if (!press.dragged && (press.pressedButtons & Qt.LeftButton) && Math.abs(pulled) > 8)
                                        press.lift();
                                    if (app.lifted && !settle.running)
                                        root.moveDrag(pulled);
                                }
                                onReleased: if (app.lifted) root.endDrag(true)
                                onCanceled: if (app.lifted) root.endDrag(false)
                                onClicked: mouse => {
                                    if (press.dragged)
                                        return;
                                    if (mouse.button === Qt.RightButton) {
                                        const at = app.mapToGlobal(app.width / 2, app.height / 2);
                                        Dock.openMenu(app.modelData, app.pinned, app.count, at.x, at.y,
                                            root.screenName, root.edge, root.depth + root.edgeGap);
                                    } else if (mouse.button === Qt.MiddleButton) {
                                        const entry = DesktopEntries.heuristicLookup(app.modelData);
                                        if (entry)
                                            AppLaunch.run(entry, null);
                                    } else {
                                        root.clickApp(app.modelData);
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Item {
                id: peek
                // the gap can be zero or negative; keep a strip the pointer can reach
                readonly property real thickness: Math.max(4, root.edgeGap)
                x: root.horizontal ? plate.x : root.edge === "left" ? 0 : parent.width - thickness
                y: !root.horizontal ? plate.y : root.edge === "top" ? 0 : parent.height - thickness
                width: root.horizontal ? plate.width : thickness
                height: root.horizontal ? thickness : plate.height
                HoverHandler { id: peekHover }
            }
        }
    }
}
