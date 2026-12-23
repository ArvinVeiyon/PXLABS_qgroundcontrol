import QtQuick
import QtTest

TestCase {
    id: tc
    name: "CleanMap"
    when: windowShown
    width: 40; height: 40

    PXLABSCleanMap {
        id: cm
        width: 40; height: 40
        mapView: ({ name: "fx", url: Qt.resolvedUrl("clean_fixture.png"), width: 40, height: 40, sha256: "x" })
    }

    function px(img, x, y) { const p = (y * 40 + x) * 4; return [img.data[p], img.data[p + 1], img.data[p + 2], img.data[p + 3]] }

    function test_clean_room_ray_and_clutter() {
        tryVerify(function() { return cm.ready }, 5000, "clean map painted")
        const cv = cm.children[0]
        wait(300)                      // putImageData is applied on the next frame
        const img = cv.getContext("2d").getImageData(0, 0, 40, 40)
        const floor = px(img, 20, 20), wall = px(img, 9, 20), ray = px(img, 35, 20), clutter = px(img, 2, 2)
        verify(floor[3] === 255 && floor[2] > floor[0], "floor drawn blue " + floor)
        verify(wall[0] > 200 && wall[3] === 255, "wall drawn white " + wall)
        compare(ray[3], 0, "ray removed (transparent)")
        compare(clutter[3], 0, "outside clutter removed")
    }

    PXLABSCleanMap { id: cmU; width: 40; height: 40
        mapView: ({ name: "u", url: Qt.resolvedUrl("clean_unknown.png"), width: 40, height: 40, sha256: "u" }) }
    PXLABSCleanMap { id: cm2; width: 40; height: 40
        mapView: ({ name: "t", url: Qt.resolvedUrl("clean_two_rooms.png"), width: 40, height: 40, sha256: "t" }) }
    PXLABSCleanMap { id: cmBig; width: 40; height: 40; maxPixels: 100
        mapView: ({ name: "b", url: Qt.resolvedUrl("clean_fixture.png"), width: 40, height: 40, sha256: "b" }) }

    function test_all_unknown_falls_back_to_raw() {
        tryVerify(function() { return cmU.fallback.length > 0 }, 5000)
        verify(!cmU.ready)
    }
    function test_separate_small_room_kept() {
        tryVerify(function() { return cm2.ready }, 5000)
        wait(300)
        const img = cm2.children[0].getContext("2d").getImageData(0, 0, 40, 40)
        verify(px(img, 28, 28)[3] === 255, "small room still drawn " + px(img, 28, 28))
    }
    function test_large_map_falls_back() {
        tryVerify(function() { return cmBig.fallback.length > 0 }, 5000)
        verify(!cmBig.ready)
    }
}
