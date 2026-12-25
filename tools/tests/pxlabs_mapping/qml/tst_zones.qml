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
}
