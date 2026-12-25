// Tests for PXLABSZones (blocked areas): read, draw, save; never lose or invent an area.
import QtQuick
import QtTest
import QGroundControl.PXLABS

TestCase {
    id: tc
    name: "Zones"
    when: windowShown
    property var zn: null
    readonly property var sq: [[0, 0], [1, 0], [1, 1], [0, 1]]

    function init() {
        Pxlabs.reset()
        const c = Qt.createComponent("PXLABSZones.qml")
        verify(c.status === Component.Ready, c.errorString())
        zn = c.createObject(tc)
    }
    function cleanup() { if (zn) zn.destroy(); zn = null }
    function reply(o) { return JSON.stringify(Object.assign({ ok: true, map: "m1", sha256: "aa", saved: false, other_image: false, zones_sha256: (o && o.sha256) || "aa", zones: [], no_glass: false }, o || {})) }
    function load(o) { zn.open("m1", "aa"); zn.reload(); Pxlabs.last("zones-get").ok(reply(o)) }
    function draw(pts) { zn.startDraft(); pts.forEach(function(p) { zn.addPoint(p[0], p[1]) }); return zn.finishDraft() }
    function sent() { return JSON.parse(Pxlabs.last("zones-put").args[2]) }

    function test_no_editing_before_a_valid_read() {
        zn.open("m1", "aa")
        verify(!zn.canEdit); zn.startDraft(); compare(zn.draft, null)
        zn.reload(); Pxlabs.last("zones-get").ok(reply({ map: "other" }))
        verify(!zn.loaded && zn.feedbackError)
        zn.reload(); Pxlabs.last("zones-get").ok(reply({ zones: [{ id: "a", name: "x", polygon: [[0, 0], [1, 1]] }] }))
        verify(!zn.canEdit)
        zn.reload(); Pxlabs.last("zones-get").ok(reply({ zones: [{ id: "a", name: "x", polygon: sq }, { id: "a", name: "y", polygon: sq }] }))
        verify(!zn.canEdit)
    }
    function test_draw_and_save() {
        load()
        const id = draw(sq)
        verify(id.length > 0)
        verify(zn.dirty); compare(Pxlabs.count("zones-put"), 0)       // nothing saved by itself
        zn.save()
        compare(sent(), { sha256: "aa", zones: [{ id: id, name: "Area 1", polygon: sq }], no_glass: false })
        verify(zn.saving && zn.dirty)
        zn.save(); compare(Pxlabs.count("zones-put"), 1)
        Pxlabs.last("zones-put").ok('{"ok":true,"map":"m1","sha256":"aa"}')
        verify(!zn.dirty && !zn.saving)
    }
    function test_bad_shapes_are_refused_and_the_drawing_stays() {
        load()
        compare(draw([[0, 0], [1, 0]]), ""); compare(zn.draft.length, 2); zn.cancelDraft()
        compare(draw([[0, 0], [1, 1], [1, 0], [0, 1]]), ""); compare(zn.draft.length, 4); zn.cancelDraft()   // crossing
        compare(draw([[0, 0], [1, 0], [2, 0]]), ""); zn.cancelDraft()                                         // a line
        compare(draw([[0, 0], [0.01, 0], [0, 0.01]]), ""); zn.cancelDraft()                                   // tiny
        verify(draw([[0, 0], [2, 0], [2, 2], [1, 0.5], [0, 2]]).length > 0)                                  // not convex: fine
        zn.startDraft()
        for (let i = 0; i < 60; ++i) zn.addPoint(Math.cos(i / 10), Math.sin(i / 10))
        compare(zn.draft.length, 50)
        zn.undoPoint(); compare(zn.draft.length, 49)
    }
    function test_empty_list_needs_the_operators_word() {
        load()
        verify(!zn.canSave)
        zn.setNoGlass(true); verify(zn.canSave)
        zn.save(); compare(sent().no_glass, true); compare(sent().zones.length, 0)
        Pxlabs.last("zones-put").ok('{"ok":true,"map":"m1","sha256":"aa"}')
        const id = draw(sq); verify(!zn.noGlass)
        zn.remove(id); verify(!zn.canSave)                             // removed again: must be confirmed again
    }
    function test_refusal_and_lost_reply_are_not_saved() {
        load()
        const id = draw(sq)
        zn.save(); Pxlabs.last("zones-put").fail(1, JSON.stringify({ ok: false, error: "refused", reason: "zone_on_cleaned_cell", zone: id }))
        verify(zn.dirty && zn.feedbackError); compare(zn.badZone, id)
        zn.save(); Pxlabs.last("zones-put").fail(4, "")
        verify(zn.dirty && zn.feedback.indexOf("Not saved") >= 0)
        zn.save(); Pxlabs.last("zones-put").ok("garbage")
        verify(zn.dirty && zn.feedbackError)
    }
    function test_other_map_version_must_be_confirmed() {
        load({ other_image: true, zones_sha256: "old", zones: [{ id: "a", name: "Glass", polygon: sq }] })
        verify(zn.shaMismatch && zn.canSave)
        zn.save(); compare(sent().sha256, "aa")
        Pxlabs.last("zones-put").ok('{"ok":true,"map":"m1","sha256":"aa"}'); verify(!zn.shaMismatch)
    }
    function test_map_switch_keeps_unsaved_edits() {
        load(); draw(sq)
        zn.open("m2", "bb"); compare(zn.zones.length, 0); verify(!zn.dirty)
        zn.reload(); Pxlabs.last("zones-get").ok(reply({ map: "m2", sha256: "bb" })); verify(!zn.hasKept)
        load(); verify(zn.hasKept); compare(zn.zones.length, 0)
        zn.restoreKept(); compare(zn.zones.length, 1); verify(zn.dirty)
    }
    function test_restore_keeps_areas_drawn_since() {
        load(); const a = draw(sq)
        zn.open("m2", "bb"); load()
        const b = draw([[2, 2], [3, 2], [3, 3]])
        zn.save(); Pxlabs.last("zones-put").ok('{"ok":true,"map":"m1","sha256":"aa"}'); verify(!zn.dirty)
        zn.restoreKept()
        compare(zn.zones.map(function(z) { return z.id }).sort(), [a, b].sort())
    }
    function test_zones_id_follows_the_saved_set() {
        load({ zones_id: "one" }); compare(zn.zonesId, "one"); draw(sq); zn.save()
        Pxlabs.last("zones-put").ok('{"ok":true,"map":"m1","sha256":"aa","zones_id":"two"}'); compare(zn.zonesId, "two")
        zn.open("m2", "bb"); compare(zn.zonesId, "")
    }
    function test_restore_never_drops_an_area() {
        const many = []
        for (let i = 0; i < 50; ++i) many.push({ id: "k" + i, name: "n", polygon: sq })
        load(); draw(sq); zn.open("m2", "bb"); load({ zones: many })
        zn.restoreKept(); compare(zn.zones.length, 50); verify(zn.hasKept); verify(zn.feedbackError); verify(!zn.dirty)
        zn.remove("k0"); zn.restoreKept(); compare(zn.zones.length, 50); verify(!zn.hasKept)
    }
    function test_both_versions_of_an_area_are_kept() {
        load({ zones: [{ id: "a", name: "old", polygon: sq }] }); zn.rename("a", "mine"); zn.open("m2", "bb")
        load({ zones: [{ id: "a", name: "other", polygon: sq }] }); zn.restoreKept()
        compare(zn.zones.map(function(z) { return z.name }).sort(), ["mine", "other"]); verify(zn.zones[0].id !== zn.zones[1].id)
    }
    function test_unfinished_area_is_kept() {
        load(); zn.startDraft(); zn.addPoint(0, 0); zn.addPoint(1, 0)
        zn.open("m2", "bb"); load(); verify(zn.hasKept)
        zn.restoreKept(); compare(zn.draft.length, 2); verify(!zn.dirty); verify(!zn.hasKept)
    }
    function test_no_version_wrong_ack_and_bounds() {
        load({ sha256: "newer" }); verify(!zn.loaded && zn.feedbackError)       // our picture is old
        load({ zones_sha256: null, zones: [{ id: "a", name: "x", polygon: sq }] }); verify(zn.shaMismatch)
        zn.save(); Pxlabs.last("zones-put").ok('{"ok":true,"map":"other"}'); verify(zn.shaMismatch && zn.feedbackError)
        zn.save(); Pxlabs.last("zones-put").ok('{"ok":true,"map":"m1","sha256":"zz"}'); verify(zn.shaMismatch)
        zn.save(); Pxlabs.last("zones-put").ok('{"ok":true,"map":"m1","sha256":"aa"}'); verify(!zn.shaMismatch)
        zn.bounds = { x0: -5, y0: -5, x1: 5, y1: 5 }
        zn.startDraft(); zn.addPoint(6, 0); compare(zn.draft.length, 0); zn.addPoint(4, 0); compare(zn.draft.length, 1)
        verify(zn.polygonProblem([[0, 0], [1e308, 0], [1e308, 1e308]]) !== "")
    }
    function test_late_reply_of_another_map_is_ignored() {
        zn.open("m1", "aa"); zn.reload()
        const old = Pxlabs.last("zones-get")
        zn.open("m2", "bb"); old.ok(reply({ zones: [{ id: "a", name: "x", polygon: sq }] }))
        verify(!zn.loaded); compare(zn.zones.length, 0)
    }
    function test_old_companion_and_dropped_request() {
        zn.open("m1", "aa"); zn.reload()
        Pxlabs.last("zones-get").fail(2, '{"ok":false,"error":"unknown command \'zones-get\'"}')
        verify(zn.feedback.indexOf("does not support") >= 0)
        zn.reload(); Pxlabs.last("zones-get").cancelSilently()
        tryVerify(function() { return !zn.loading }, 1000)
        verify(!zn.loaded)
    }

    // ---- obstacle removed
    readonly property var spot: [[2, 2], [2.5, 2], [2.5, 2.5], [2, 2.5]]
    function drawGone(pts) { zn.startCleared(); pts.forEach(function(p) { zn.addPoint(p[0], p[1]) }); return zn.finishDraft() }
    function test_removed_obstacle_only_when_the_rover_knows_it() {
        load(); zn.startCleared(); compare(zn.draft, null); draw(sq); zn.save(); verify(sent().cleared === undefined)
    }
    function test_removed_obstacle_is_saved_apart_from_blocked() {
        load({ cleared: [], zones: [{ id: "a", name: "Glass", polygon: sq }] })
        const id = drawGone(spot); verify(id.length > 0); compare(zn.zones.length, 1); verify(zn.dirty)
        zn.save(); compare(sent().cleared, [{ id: id, name: "Removed 1", polygon: spot }]); compare(sent().zones.length, 1)
        Pxlabs.last("zones-put").ok('{"ok":true,"map":"m1","sha256":"aa"}'); verify(zn.feedback.indexOf("accepted again") >= 0)
        zn.rename(id, "Box"); compare(zn.cleared[0].name, "Box"); compare(zn.zones[0].name, "Glass")
        zn.remove(id); compare(zn.cleared.length, 0); compare(zn.zones.length, 1); zn.save(); compare(sent().cleared, [])
    }
    function test_removed_obstacle_limits() {
        load({ cleared: [], no_glass: true }); compare(drawGone([[0, 0], [2, 0], [2, 2], [0, 2]]), ""); compare(zn.draft.length, 4); zn.cancelDraft()
        for (let i = 0; i < 10; ++i) verify(drawGone(spot).length > 0)
        zn.startCleared(); compare(zn.draft, null); verify(zn.feedbackError)
        verify(draw(sq).length > 0); compare(zn.zones.length, 1)            // a normal area after it is a blocked one
    }
    function test_bad_removed_list_is_read_only() {
        load({ cleared: null }); verify(!zn.loaded)
        load({ cleared: [{ id: "a", name: "x", polygon: [[0, 0], [3, 0], [3, 3]] }] }); verify(!zn.loaded)
        load({ cleared: [{ id: "a", name: "x", polygon: spot }], zones: [{ id: "a", name: "y", polygon: sq }] }); verify(!zn.loaded)
    }
    function test_removed_obstacle_survives_a_crash() {
        zn.destroy(); store = {}; zn = again()
        load({ cleared: [] }); drawGone(spot); zn.startCleared(); zn.addPoint(3, 3); wait(500)
        let b = again(); b.open("m1", "aa"); b.reload(); Pxlabs.last("zones-get").ok(reply({ cleared: [] }))
        verify(b.hasKept); b.restoreKept(); compare(b.cleared.length, 1); compare(b.zones.length, 0); compare(b.draftKind, "cleared"); compare(b.draft.length, 1); b.destroy()
        b = again(); b.open("m1", "aa"); b.reload(); Pxlabs.last("zones-get").ok(reply())       // older rover software
        b.restoreKept(); compare(b.cleared.length, 0); verify(b.hasKept && b.feedbackError && !b.dirty); b.destroy()
    }

    // ---- crash protection
    property var store: ({})
    function again(cfg) {                     // a new start of G-Control with the same settings file
        const c = Qt.createComponent("PXLABSZones.qml")
        return c.createObject(tc, { loadFn: function(k, d) { return tc.store[k] !== undefined ? tc.store[k] : d }, saveFn: function(k, v) { tc.store[k] = v } })
    }
    function test_crash_keeps_areas_and_unfinished_one() {
        zn.destroy(); store = {}; zn = again()
        load(); draw(sq); zn.startDraft(); zn.addPoint(3, 3); zn.addPoint(4, 3); wait(500)
        const puts = Pxlabs.count("zones-put"), b = again()         // no closing, no destructor of the first one
        b.open("m1", "aa"); b.reload(); Pxlabs.last("zones-get").ok(reply())
        verify(b.hasKept); compare(b.zones.length, 0); verify(!b.hasUnsaved); compare(Pxlabs.count("zones-put"), puts)   // never sent alone
        b.restoreKept(); compare(b.zones.length, 1); compare(b.draft.length, 2); verify(b.dirty)
        b.cancelDraft(); b.save(); Pxlabs.last("zones-put").ok('{"ok":true,"map":"m1","sha256":"aa"}'); wait(500)
        compare(store["pxlabs_unsaved_zones"], "{}"); b.destroy()
    }
    function test_save_that_arrived_is_not_offered_again() {
        zn.destroy(); store = {}; zn = again()
        load(); draw(sq); const list = zn.zones; wait(500)
        const b = again(); b.open("m1", "aa"); b.reload(); Pxlabs.last("zones-get").ok(reply({ saved: true, zones: list })); verify(!b.hasKept); b.destroy()
    }
    function test_damaged_copy_is_ignored() {
        zn.destroy(); store = { pxlabs_unsaved_zones: "{bad" }; zn = again(); compare(Object.keys(zn._kept).length, 0)
        zn.destroy(); store = { pxlabs_unsaved_zones: JSON.stringify({ "m1|aa": { zones: [{ id: "a" }], dirty: true }, "m2|aa": null }) }; zn = again()
        compare(Object.keys(zn._kept).length, 0)
    }
    function test_areas_are_read_by_themselves() {
        zn.destroy(); zn = Qt.createComponent("PXLABSZones.qml").createObject(tc, { autoMs: 20 })
        zn.open("m1", "aa"); verify(zn.notShown); const c = Pxlabs.count("zones-get")
        tryVerify(function() { return Pxlabs.count("zones-get") === c + 1 }, 1000)
        Pxlabs.last("zones-get").fail(4, ""); verify(zn.notShown)
        tryVerify(function() { return Pxlabs.count("zones-get") === c + 2 }, 1000)       // asks again
        Pxlabs.last("zones-get").ok(reply()); verify(!zn.notShown); wait(300); compare(Pxlabs.count("zones-get"), c + 2)
    }
    function test_two_unfinished_areas_are_both_kept() {
        load(); zn.startDraft(); sq.forEach(function(p) { zn.addPoint(p[0], p[1]) }); zn.open("m2", "bb")
        load(); zn.startDraft(); zn.addPoint(5, 5); zn.addPoint(6, 5); zn.open("m2", "bb")
        load(); zn.restoreKept(); compare(zn.zones.length, 1); compare(zn.draft.length, 2)
    }
    function test_second_unsaved_set_does_not_replace_the_first() {
        load(); draw(sq); zn.open("m2", "bb"); load(); draw([[2, 2], [3, 2], [3, 3]]); zn.open("m2", "bb"); load()
        zn.restoreKept(); compare(zn.zones.length, 2)
    }
}
