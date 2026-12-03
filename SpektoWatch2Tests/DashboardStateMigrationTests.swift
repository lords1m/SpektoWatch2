import XCTest
@testable import SpektoWatch2

final class DashboardStateMigrationTests: XCTestCase {

    func testDefaultStateHasAllPresetSlots() {
        let state = DashboardStateFactory.defaultState()
        XCTAssertEqual(state.presetSlots.count, PresetCatalogue.all.count)
        XCTAssertEqual(Set(state.presetSlots.map(\.presetID)), Set(PresetCatalogue.all.map(\.id)))
    }

    func testMigrateV1DeactivatedPresetBecomesCustomLayout() {
        let widgets = [WidgetConfiguration(type: .waterfall, size: WidgetConfiguration.defaultSize(for: .waterfall))]
        let v1 = DashboardLayout(name: "Preset: waterfall", widgets: widgets)
        let migrated = DashboardStateMigration.migrateFromV1(
            DashboardV1Snapshot(layouts: [v1], activeLayoutIndex: 0)
        )
        XCTAssertNil(migrated.presetSlots.first { $0.presetID == "waterfall" })
        XCTAssertEqual(migrated.customLayouts.first?.name, "Preset: waterfall")
        XCTAssertTrue(migrated.customLayouts.first?.widgets.isEmpty == true)
        if case .preset(let id) = migrated.navigation {
            XCTAssertEqual(id, "overview")
        } else {
            XCTFail("Expected preset navigation")
        }
    }

    func testMigrateV1CustomLayout() {
        let custom = DashboardLayout(name: "Mein Messplatz", widgets: [])
        let migrated = DashboardStateMigration.migrateFromV1(
            DashboardV1Snapshot(layouts: [custom], activeLayoutIndex: 0)
        )
        XCTAssertEqual(migrated.customLayouts.count, 1)
        XCTAssertEqual(migrated.customLayouts.first?.name, "Mein Messplatz")
        if case .custom = migrated.navigation {} else {
            XCTFail("Expected custom navigation")
        }
    }

    func testReconcileAddsMissingActivePresetSlot() {
        let state = DashboardStateV2(
            presetSlots: PresetCatalogue.all.filter { $0.id != "tone" }.map {
                PresetSlot(presetID: $0.id, widgets: PresetCompositions.widgets(forPresetID: $0.id))
            },
            customLayouts: [],
            navigation: .preset(activePresetID: "overview")
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        guard let data = try? encoder.encode(state),
              var decoded = try? decoder.decode(DashboardStateV2.self, from: data) else {
            return XCTFail("encode/decode failed")
        }
        decoded = DashboardManager.reconcileSlots(decoded)
        XCTAssertTrue(decoded.presetSlots.contains { $0.presetID == "tone" })
        XCTAssertFalse(decoded.presetSlots.contains { $0.presetID == "lab" })
        XCTAssertFalse(decoded.presetSlots.contains { $0.presetID == "phase" })
        XCTAssertFalse(decoded.presetSlots.contains { $0.presetID == "waterfall" })
        XCTAssertFalse(decoded.presetSlots.contains { $0.presetID == "masking" })
    }

    func testLegacyRemovedWidgetTypeIsSkippedOnDecode() throws {
        let json = """
        {
          "presetID": "overview",
          "widgets": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "type": "Sound Masking",
              "gridPosition": { "index": 0 },
              "size": { "columns": 2, "rows": 1 },
              "settings": {}
            },
            {
              "id": "22222222-2222-2222-2222-222222222222",
              "type": "Pegel-Meter",
              "gridPosition": { "index": 1 },
              "size": { "columns": 2, "rows": 1 },
              "settings": {}
            }
          ]
        }
        """
        let slot = try JSONDecoder().decode(PresetSlot.self, from: Data(json.utf8))
        XCTAssertEqual(slot.widgets.count, 1)
        XCTAssertEqual(slot.widgets.first?.type, .levelMeter)
    }

    func testRemovedLabWidgetIsSkippedOnDecode() throws {
        let json = """
        {
          "presetID": "overview",
          "widgets": [
            {
              "id": "33333333-3333-3333-3333-333333333333",
              "type": "Spektralanalyse-Labor",
              "gridPosition": { "index": 0 },
              "size": { "columns": 1, "rows": 1 },
              "settings": {},
              "displayStyle": "icon"
            },
            {
              "id": "44444444-4444-4444-4444-444444444444",
              "type": "Tongenerator",
              "gridPosition": { "index": 1 },
              "size": { "columns": 1, "rows": 1 },
              "settings": {},
              "displayStyle": "icon"
            }
          ]
        }
        """
        let slot = try JSONDecoder().decode(PresetSlot.self, from: Data(json.utf8))
        XCTAssertEqual(slot.widgets.map(\.type), [.toneGenerator])
    }
}
