// Fake-bus tests for PXLABSPlaces (named places stored on the rover).
import QtQuick
import QtTest
import QGroundControl.PXLABS

TestCase {
    id: tc
    name: "Places"
    property var pl: null
    readonly property string v5: '{"ok":true,"map":"house_map_v5","sha256":"S1","places":[{"id":"a","name":"Kitchen","x":1,"y":2,"yaw":null}],"updated_utc":"2026-12-24T10:00:00Z"}'

    function init() {
        Pxlabs.reset()
        const c = Qt.createComponent("PXLABSPlaces.qml")
        verify(c.status === Component.Ready, c.errorString())
        pl = c.createObject(tc)
    }
    function cleanup() { if (pl) pl.destroy(); pl = null }
    function loaded() { pl.open("house_map_v5", "S1"); Pxlabs.last("places-get").ok(v5); verify(pl.loaded) }

    function test_open_reads_from_rover() {
        pl.open("house_map_v5", "S1")
        compare(Pxlabs.last("places-get").args[1], "house_map_v5")
        verify(!pl.canEdit)                                   // read-only until loaded
        Pxlabs.last("places-get").ok(v5)
        compare(pl.places.length, 1); compare(pl.places[0].name, "Kitchen")
        verify(pl.canEdit); verify(!pl.shaMismatch)
    }
    function test_no_edit_when_load_failed() {
        pl.open("house_map_v5", "S1")
        Pxlabs.last("places-get").fail(3, "")
        verify(!pl.loaded)
        compare(pl.add("Door", 0, 0, null), "")
        compare(Pxlabs.count("places-put"), 0)                // never overwrites the rover blindly
    }
    function test_add_saves_whole_set() {
        loaded()
        const id = pl.add("Door", 3.5, -1, 0.5)
        verify(id.length > 0)
        verify(pl.dirty)
        const put = Pxlabs.last("places-put")
        const doc = JSON.parse(put.args[2])
        compare(doc.map, "house_map_v5"); compare(doc.sha256, "S1"); compare(doc.places.length, 2)
        put.ok('{"ok":true,"count":2}')
        verify(!pl.dirty)
    }
    function test_duplicate_and_empty_names_refused() {
        loaded()
        compare(pl.add("kitchen", 0, 0, null), "")            // case-insensitive duplicate
        compare(pl.add("   ", 0, 0, null), "")
        verify(!pl.rename("a", ""))
        compare(Pxlabs.count("places-put"), 0)
    }
    function test_saves_serialised_latest_wins() {
        loaded()
        pl.add("P1", 0, 0, null)
        pl.add("P2", 1, 1, null)                              // while P1 save in flight
        compare(Pxlabs.count("places-put"), 1)
        Pxlabs.last("places-put").ok('{"ok":true}')
        verify(pl.dirty)                                      // P2 not yet confirmed
        tryVerify(function() { return Pxlabs.count("places-put") === 2 }, 1000)
        compare(JSON.parse(Pxlabs.last("places-put").args[2]).places.length, 3)
        Pxlabs.last("places-put").ok('{"ok":true}')
        verify(!pl.dirty)
    }
    function test_failed_save_keeps_edit_for_retry() {
        loaded()
        pl.move("a", 5, 6)
        Pxlabs.last("places-put").fail(4, "")
        verify(pl.dirty)
        compare(pl.places[0].x, 5)
        verify(pl.feedbackError)
        pl.save()
        Pxlabs.last("places-put").ok('{"ok":true}')
        verify(!pl.dirty)
    }
    function test_yaw_set_and_cleared() {
        loaded()
        verify(pl.setYaw("a", Math.PI / 2))
        compare(pl.places[0].yaw, Math.PI / 2)
        Pxlabs.last("places-put").ok('{"ok":true}')
        verify(pl.setYaw("a", null))
        compare(pl.places[0].yaw, null)
    }
    function test_sha_mismatch_flagged() {
        pl.open("house_map_v5", "S2")
        Pxlabs.last("places-get").ok(v5)
        verify(pl.shaMismatch)
    }
    function test_invalid_rover_places_ignored() {
        pl.open("house_map_v5", "S1")
        Pxlabs.last("places-get").ok('{"ok":true,"map":"house_map_v5","sha256":null,"places":[{"id":"a","name":"A","x":1,"y":2,"yaw":null},{"id":"","name":"B","x":1,"y":2},{"id":"c","name":"C","x":"1","y":2}]}')
        compare(pl.places.length, 1)
        verify(pl.feedbackError)
        verify(!pl.canEdit)                                   // R12-1: read-only, never overwrite
        compare(pl.add("New", 0, 0, null), "")
        verify(!pl.rename("a", "Other"))
        compare(Pxlabs.count("places-put"), 0)
    }
    function test_duplicate_ids_read_only() {
        pl.open("house_map_v5", "S1")
        Pxlabs.last("places-get").ok('{"ok":true,"map":"house_map_v5","sha256":"S1","places":[{"id":"a","name":"A","x":1,"y":2,"yaw":null},{"id":"a","name":"B","x":3,"y":4,"yaw":null}]}')
        verify(pl.loaded); verify(!pl.canEdit)
    }
    function test_missing_map_identity_rejected() {
        pl.open("house_map_v5", "S1")
        Pxlabs.last("places-get").ok('{"ok":true,"sha256":"S1","places":[]}')
        verify(!pl.loaded)
    }
    function test_switch_map_keeps_pending_save_for_old_map() {
        loaded()
        pl.add("P1", 0, 0, null)                              // put #1 in flight for v5
        pl.add("P2", 1, 1, null)                              // queued snapshot for v5
        pl.open("house_map_v4", "S9")                         // switch before the queue runs
        Pxlabs.last("places-put").ok('{"ok":true}')           // #1 done
        tryVerify(function() { return Pxlabs.count("places-put") === 2 }, 1000)
        const second = Pxlabs.last("places-put")
        compare(second.args[1], "house_map_v5")               // still A's name ...
        compare(JSON.parse(second.args[2]).places.length, 3)  // ... with A's full set
        second.ok('{"ok":true}')
        verify(pl.feedback.indexOf("house_map_v5") >= 0)
        // B was never written with an empty list
        compare(Pxlabs.calls.filter(function(r) { return r.args[0] === "places-put" && r.args[1] === "house_map_v4" }).length, 0)
    }
    function test_switch_during_get_reads_new_map() {
        pl.open("house_map_v5", "S1")
        const old = Pxlabs.last("places-get")
        pl.open("house_map_v4", "S9")                         // B's read skipped: A's GET in flight
        old.ok(v5)
        tryVerify(function() { return Pxlabs.last("places-get").args[1] === "house_map_v4" }, 1000)
    }
    function test_version_mismatch_keeps_stored_sha_until_confirmed() {
        pl.open("house_map_v5", "S2")
        Pxlabs.last("places-get").ok(v5)                      // stored S1, map now S2
        verify(pl.shaMismatch)
        pl.move("a", 2, 2)
        compare(JSON.parse(Pxlabs.last("places-put").args[2]).sha256, "S1")   // not silently re-stamped
        Pxlabs.last("places-put").ok('{"ok":true}')
        verify(pl.shaMismatch)
        pl.acceptVersion()
        compare(JSON.parse(Pxlabs.last("places-put").args[2]).sha256, "S2")
        Pxlabs.last("places-put").ok('{"ok":true}')
        verify(!pl.shaMismatch)
    }
    function test_failed_save_then_switch_keeps_edits() {
        loaded()
        pl.add("P1", 0, 0, null)
        Pxlabs.last("places-put").fail(4, "")                 // fails while v5 is still open
        verify(pl.dirty)
        pl.open("house_map_v4", "S9")
        Pxlabs.last("places-get").ok('{"ok":true,"map":"house_map_v4","sha256":"S9","places":[]}')
        compare(pl.unsavedCount, -1)                          // nothing to restore for v4
        pl.open("house_map_v5", "S1")
        Pxlabs.last("places-get").ok(v5)
        compare(pl.unsavedCount, 2)                           // v5 edit kept, offered back
        pl.restoreUnsaved()
        compare(JSON.parse(Pxlabs.last("places-put").args[2]).places.length, 2)
    }
    function test_switch_then_failure_keeps_edits() {
        loaded()
        pl.add("P1", 0, 0, null)
        pl.open("house_map_v4", "S9")                         // switch while the PUT runs
        Pxlabs.last("places-put").fail(4, "")
        verify(pl.feedbackError)
        Pxlabs.last("places-get").ok('{"ok":true,"map":"house_map_v4","sha256":"S9","places":[]}')
        pl.open("house_map_v5", "S1")
        tryVerify(function() { return Pxlabs.last("places-get").args[1] === "house_map_v5" }, 1000)
        Pxlabs.last("places-get").ok(v5)
        compare(pl.unsavedCount, 2)
    }
    function test_failed_reload_disables_editing() {
        loaded()
        verify(pl.canEdit)
        pl.reload()
        verify(!pl.canEdit)
        Pxlabs.last("places-get").fail(3, "")
        verify(!pl.canEdit)
        compare(pl.add("X", 0, 0, null), "")
        compare(Pxlabs.count("places-put"), 0)
        pl.reload()
        Pxlabs.last("places-get").ok('{"ok":true,"map":"other","places":[]}')   // wrong map
        verify(!pl.canEdit)
    }
    function test_reopen_new_version_rereads() {
        loaded()
        pl.open("house_map_v5", "S3")
        compare(Pxlabs.count("places-get"), 2)
    }
    function test_late_reply_for_old_map_ignored() {
        pl.open("house_map_v5", "S1")
        const old = Pxlabs.last("places-get")
        pl.open("house_map_v4", "S9")
        old.ok(v5)
        compare(pl.places.length, 0)
        compare(pl.mapName, "house_map_v4")
    }
    function test_wrong_map_reply_rejected() {
        pl.open("house_map_v4", "S9")
        Pxlabs.last("places-get").ok(v5)                      // reply names another map
        verify(!pl.loaded)
    }
    function test_pixel_round_trip() {
        const mv = { width: 134, height: 151, resolution: 0.05, origin: [-3.2, -4.1, 0] }
        const p = pl.toPixel(mv, 1.0, 2.0)
        const m = pl.toMap(mv, p.px, p.py)
        verify(Math.abs(m.x - 1.0) < 1e-9 && Math.abs(m.y - 2.0) < 1e-9)
        compare(pl.toPixel(mv, -3.2, -4.1).py, 151)          // origin = bottom-left
    }

    property var store: ({})
    function again() {
        const c = Qt.createComponent("PXLABSPlaces.qml")
        return c.createObject(tc, { loadFn: function(k, d) { return tc.store[k] !== undefined ? tc.store[k] : d }, saveFn: function(k, v) { tc.store[k] = v } })
    }
    function test_crash_keeps_unsaved_places() {
        pl.destroy(); store = {}; pl = again(); loaded()
        pl.add("Door", 3, 3, null); wait(500)                 // the rover never answered, then the crash
        const puts = Pxlabs.count("places-put"), b = again()
        b.open("house_map_v5", "S1"); Pxlabs.last("places-get").ok(v5)
        compare(b.unsavedCount, 2); compare(b.places.length, 1); verify(!b.hasUnsaved); compare(Pxlabs.count("places-put"), puts)
        b.restoreUnsaved(); compare(b.places.length, 2); compare(Pxlabs.count("places-put"), puts + 1)
        Pxlabs.last("places-put").ok('{"ok":true}'); wait(500); compare(store["pxlabs_unsaved_places"], "{}"); b.destroy()
    }
    function test_places_that_arrived_are_not_offered_again() {
        pl.destroy(); store = { pxlabs_unsaved_places: '{"house_map_v5":{"sha":"S1","list":[{"id":"a","name":"Kitchen","x":1,"y":2,"yaw":null}]},"bad":{"list":[{"id":1}]}}' }
        pl = again(); compare(Object.keys(pl._unsaved), ["house_map_v5"]); loaded(); compare(pl.unsavedCount, -1)
    }
}
