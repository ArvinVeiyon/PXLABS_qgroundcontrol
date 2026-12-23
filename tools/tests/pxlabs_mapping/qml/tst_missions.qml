// Tests for PXLABSMissions (indoor mission editor, no Go).
import QtQuick
import QtTest

TestCase {
    id: tc
    name: "Missions"
    property var ms: null
    property var store: ({})
    QtObject {
        id: fakePlaces
        property var places: [ { id: "a", name: "Kitchen", x: 0, y: 0, yaw: null },
                               { id: "b", name: "Door",    x: 3, y: 4, yaw: null } ]
    }
    function init() {
        store = {}
        const c = Qt.createComponent("PXLABSMissions.qml")
        verify(c.status === Component.Ready, c.errorString())
        ms = c.createObject(tc, { places: fakePlaces,
                                  loadFn: function(k, d) { return tc.store[k] !== undefined ? tc.store[k] : d },
                                  saveFn: function(k, v) { tc.store[k] = v } })
        ms.open("house_map_v5")
    }
    function cleanup() { if (ms) ms.destroy(); ms = null }

    function test_create_add_steps_and_persist() {
        verify(ms.create("Patrol").length > 0)
        verify(ms.addStep("a", 0)); verify(ms.addStep("b", 30))
        compare(ms.currentMission.steps.length, 2)
        compare(ms.lengthM(ms.currentMission), 5)
        const saved = JSON.parse(store["pxlabs_missions_house_map_v5"])
        compare(saved[0].steps[1].wait_s, 30)
        // reopen from storage
        ms.open("other"); ms.open("house_map_v5")
        compare(ms.currentMission.name, "Patrol")
    }
    function test_unknown_place_refused() {
        ms.create("M")
        verify(!ms.addStep("zzz", 0))
    }
    function test_deleted_place_flagged() {
        ms.create("M"); ms.addStep("a", 0); ms.addStep("b", 0)
        fakePlaces.places = [ fakePlaces.places[0] ]
        verify(ms.check(ms.currentMission).join(" ").indexOf("deleted") >= 0)
        fakePlaces.places = [ { id: "a", name: "Kitchen", x: 0, y: 0, yaw: null }, { id: "b", name: "Door", x: 3, y: 4, yaw: null } ]
    }
    function test_reorder_wait_clamp_remove() {
        ms.create("M"); ms.addStep("a", 0); ms.addStep("b", 0)
        verify(ms.moveStep(0, 1))
        compare(ms.currentMission.steps[0].place, "b")
        verify(!ms.moveStep(1, 1))                      // out of range
        verify(ms.setWait(0, 9999))
        compare(ms.currentMission.steps[0].wait_s, 600)
        verify(ms.removeStep(0))
        compare(ms.currentMission.steps.length, 1)
    }
    function test_duplicate_names_refused_and_delete() {
        ms.create("A")
        compare(ms.create("a"), "")
        verify(ms.removeMission())
        compare(ms.missions.length, 0)
        compare(ms.current, "")
    }
    function test_missions_are_per_map() {
        ms.create("On v5")
        ms.open("house_map_v4")
        compare(ms.missions.length, 0)
    }
    function test_corrupt_storage_read_only_and_kept() {
        store["pxlabs_missions_bad"] = "{not json"
        ms.open("bad")
        compare(ms.missions.length, 0)
        verify(ms.feedbackError); verify(ms.readOnly)
        compare(ms.create("X"), "")
        compare(store["pxlabs_missions_bad"], "{not json")        // original untouched
        ms.discardBad()
        verify(!ms.readOnly)
        verify(ms.create("X").length > 0)
    }
    function test_duplicate_ids_read_only() {
        store["pxlabs_missions_dup"] = JSON.stringify([{ id: "m1", name: "A", steps: [] }, { id: "m1", name: "B", steps: [] }])
        ms.open("dup")
        verify(ms.readOnly)
        verify(!ms.rename("C"))
        ms.discardBad()
        compare(ms.missions.length, 1)
    }
    function test_invalid_entry_read_only() {
        store["pxlabs_missions_inv"] = JSON.stringify([{ id: "m1", name: "A", steps: [] }, { id: "m2", name: "", steps: [] }])
        ms.open("inv")
        verify(ms.readOnly)
        compare(ms.missions.length, 1)
        compare(JSON.parse(store["pxlabs_missions_inv"]).length, 2)   // not overwritten
    }
    function test_suggest_name_case_folding() {
        verify(ms.create("Mission 1").length > 0)
        verify(ms.rename("mission 1"))
        const n = ms.suggestName()
        verify(n !== "Mission 1", n)
        verify(ms.create(n).length > 0)
    }
    function test_no_go_function_exists() {
        verify(typeof ms.start === "undefined" && typeof ms.go === "undefined" && typeof ms.send === "undefined")
    }
}
