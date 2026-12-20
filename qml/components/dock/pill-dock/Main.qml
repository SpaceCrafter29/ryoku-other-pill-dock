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
// it back. Pins, size, edge and auto-hide are Ryoku's own dock settings.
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
    // how far a zoomed icon reaches past its slot on one side; the first and
    // last app get that much extra room so the pill edge stays even
    function overhang(id) { return Math.max(0, ((root.iconSize - 6) * root.zoomFor(id) - root.iconSize) / 2); }
    readonly property real startExtra: root.apps.length ? root.overhang(root.apps[0]) : 0
    readonly property real endExtra: root.apps.length ? root.overhang(root.apps[root.apps.length - 1]) : 0
    readonly property real spacing: 8
    readonly property real depth: root.iconSize + root.pad * 2
    readonly property bool fullscreenHere: Wm.outputHasFullscreen(root.screenName)
    readonly property bool hovering: plateHover.hovered || peekHover.hovered
    readonly property bool revealed: root.stageEditing
        || ((!root.autohide || !Dock.anyFocused) && !root.fullscreenHere)
        || root.hovering
        || (Dock.menuOpen && Dock.menuScreen === root.screenName)

    // icons with wide transparent margins get a little extra size
    readonly property var zoom: ({ "claude": 1.25, "kitty": 1.1, "tunes": 1.06, "modrinth": 1.05 })
    function zoomFor(id) {
        const k = String(id || "").toLowerCase();
        for (const key in root.zoom)
            if (k.indexOf(key) !== -1)
                return root.zoom[key];
        return 1.0;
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
    Component.onCompleted: root.publishInset()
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
                width: root.horizontal ? row.implicitWidth + root.pad * 2 + root.startExtra + root.endExtra : root.depth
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
                    anchors.horizontalCenterOffset: root.horizontal ? (root.startExtra - root.endExtra) / 2 : 0
                    columns: root.horizontal ? Math.max(1, root.apps.length) : 1
                    spacing: root.spacing

                    Repeater {
                        model: root.apps

                        delegate: Item {
                            id: app
                            required property string modelData
                            readonly property int count: Dock.countFor(app.modelData)
                            readonly property bool pinned: root.pins.includes(app.modelData)
                            readonly property bool focusedApp: Dock.activeClass === app.modelData

                            width: root.iconSize
                            height: root.iconSize
                            z: tapHover.hovered ? 2 : 1

                            Item {
                                id: iconBox
                                anchors.fill: parent
                                transformOrigin: root.edge === "top" ? Item.Top
                                    : root.edge === "left" ? Item.Left
                                    : root.edge === "right" ? Item.Right : Item.Bottom
                                scale: root.magnify && tapHover.hovered ? 1.18 : 1.0
                                Behavior on scale { NumberAnimation { duration: Tokens.snap; easing.type: Tokens.ease } }

                                IconImage {
                                    anchors.centerIn: parent
                                    readonly property real z0: root.zoomFor(app.modelData)
                                    width: (root.iconSize - 6) * z0
                                    height: width
                                    source: Dock.iconFor(app.modelData) || Icons.path("application-x-executable")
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
                                visible: root.labels && tapHover.hovered && root.horizontal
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

                            HoverHandler { id: tapHover; cursorShape: Qt.PointingHandCursor }

                            TapHandler {
                                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                onSingleTapped: (point, button) => {
                                    if (button === Qt.RightButton) {
                                        const at = app.mapToGlobal(app.width / 2, app.height / 2);
                                        Dock.openMenu(app.modelData, app.pinned, app.count, at.x, at.y,
                                            root.screenName, root.edge, root.depth + root.edgeGap);
                                    } else if (button === Qt.MiddleButton) {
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
