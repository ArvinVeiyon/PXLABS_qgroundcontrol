// PXLABSSafety: 4 x 4 m room (walls at 0.5 and 3.45 m) with a 0.5 m wide passage at x 1.75..2.25, y 1.45..2.5.
import QtQuick
import QtTest

TestCase {
    id: tc
    name: "Safety"
    when: windowShown
    width: 80; height: 80
    QtObject { id: fakeNav; property bool fresh: true; property var status: ({}) }
    QtObject { id: fakeZones; property string mapName: "m"; property var zones: []; property var cleared: []; property bool loaded: true; property bool dirty: false; property bool shaMismatch: false }
    PXLABSSafety { id: sf; nav: fakeNav; zones: fakeZones
        mapView: ({ name: "m", url: Qt.resolvedUrl("safety_corridor.png"), width: 80, height: 80, resolution: 0.05, origin: [0, 0, 0], sha256: "s" }) }
    function init() { fakeNav.status = {}; fakeZones.zones = []; fakeZones.cleared = []; fakeZones.dirty = false; tryVerify(function() { return sf.ready }, 5000) }

    function test_open_floor_is_clear() {
        const r = sf.check({ x: 1.2, y: 1.0, yaw: 0 }, [])
        compare(r.level, "clear"); compare(sf.hint(r), ""); compare(sf.placeProblem(1.2, 1.0), "")
    }
    function test_wall_colours_the_right_side() {
        let r = sf.check({ x: 3.45 - 0.345 - 0.05, y: 1.2, yaw: 0 }, [])            // front 5 cm from the wall
        compare(r.sides.front, "inside"); compare(r.sides.rear, "clear"); compare(r.level, "inside"); verify(r.hits.length > 0)
        verify(r.where.indexOf("front") >= 0); verify(sf.hint(r).indexOf("front") >= 0)
        r = sf.check({ x: 3.45 - 0.345 - 0.15, y: 1.2, yaw: 0 }, []); compare(r.sides.front, "near"); compare(r.hits.length, 0)
        r = sf.check({ x: 3.45 - 0.225 - 0.05, y: 1.2, yaw: Math.PI / 2 }, []); compare(r.sides.right, "inside"); compare(r.sides.left, "clear")
    }
    function test_narrow_passage() {
        compare(sf.placeProblem(2.0, 2.0), "too narrow here")
        compare(sf.placeProblem(0.1, 0.1), "not mapped"); compare(sf.placeProblem(0.52, 2), "on an obstacle")
        const r = sf.check({ x: 2.0, y: 2.0, yaw: Math.PI / 2 }, [])
        compare(r.sides.left, "inside"); compare(r.sides.right, "inside"); compare(r.sides.front, "clear")
    }
    function test_single_point_at_a_corner_is_shown() {
        const r = sf.check({ x: 1.2, y: 1.0, yaw: 0 }, [{ u: 0.38, v: 0.24 }])
        compare(r.level, "inside"); verify(r.sides.front === "inside" || r.sides.left === "inside"); compare(r.sides.rear, "clear"); compare(r.where, "front left")
    }
    function test_distance_from_the_rover_is_used() {
        compare(sf.pad, 0.10); verify(!sf.fromRover)
        fakeNav.status = { safety_m: 0.20 }; compare(sf.pad, 0.20); verify(sf.fromRover)
        compare(sf.check({ x: 3.45 - 0.345 - 0.15, y: 1.2, yaw: 0 }, []).sides.front, "inside")
        fakeNav.status = { safety_m: 7 }; compare(sf.pad, 0.10); fakeNav.status = { safety_m: "x" }; compare(sf.pad, 0.10)
    }
    function test_blocked_area_and_lidar_count() {
        compare(sf.check({ x: 1.2, y: 1.0, yaw: 0 }, [{ u: 0.40, v: 0 }]).sides.front, "inside")
        compare(sf.check({ x: 1.2, y: 1.0, yaw: 0 }, [{ u: 0.1, v: 0.1 }]).level, "clear")     // the rover's own body
        fakeZones.zones = [{ id: "z", name: "z", polygon: [[0.6, 0.6], [1.6, 0.6], [1.6, 0.8], [0.6, 0.8]] }]
        compare(sf.check({ x: 1.2, y: 1.0, yaw: 0 }, []).sides.right, "inside")
        compare(sf.placeProblem(1.1, 0.7), "on an obstacle")
        fakeZones.mapName = "other"; compare(sf.placeProblem(1.1, 0.7) === "on an obstacle", false); fakeZones.mapName = "m"
    }
    function test_removed_obstacle_opens_only_the_saved_map() {
        const p = { x: 3.45 - 0.345 - 0.05, y: 1.2, yaw: 0 }, wall = [[3.4, 0.5], [3.6, 0.5], [3.6, 2], [3.4, 2]]
        fakeZones.cleared = [{ id: "c", name: "c", polygon: wall }]; compare(sf.check(p, []).sides.front, "clear")
        compare(sf.check(p, [{ u: 0.40, v: 0 }]).sides.front, "inside")                 // the lidar still counts
        fakeZones.zones = [{ id: "z", name: "z", polygon: wall }]; compare(sf.check(p, []).sides.front, "inside")   // blocked wins
        fakeZones.zones = []; fakeZones.dirty = true; compare(sf.check(p, []).sides.front, "inside")                // not saved yet
    }
    function test_nothing_is_claimed_before_the_map_is_read() {
        const c = Qt.createComponent("PXLABSSafety.qml"), o = c.createObject(null, {})
        verify(!o.ready); compare(o.placeProblem(1, 1), ""); compare(o.check({ x: 1, y: 1, yaw: 0 }, []).level, "unknown"); o.destroy()
    }
}
