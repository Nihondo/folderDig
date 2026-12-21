// MARK: - ModifierClickKeysTests.swift

import CoreGraphics
import XCTest

final class ModifierClickKeysTests: XCTestCase {
    func testSingleKeysMatchTheirFlag() {
        XCTAssertTrue(ModifierClickKeys.command.matches(.maskCommand))
        XCTAssertTrue(ModifierClickKeys.option.matches(.maskAlternate))
        XCTAssertTrue(ModifierClickKeys.shift.matches(.maskShift))
        XCTAssertTrue(ModifierClickKeys.control.matches(.maskControl))
        XCTAssertTrue(ModifierClickKeys.function.matches(.maskSecondaryFn))
    }

    func testCombinationRequiresAllKeys() {
        let keys: ModifierClickKeys = [.option, .shift]
        XCTAssertTrue(keys.matches([.maskAlternate, .maskShift]))
        XCTAssertFalse(keys.matches(.maskAlternate))
        XCTAssertFalse(keys.matches(.maskShift))
    }

    func testExtraModifierPreventsMatch() {
        XCTAssertFalse(ModifierClickKeys.command.matches([.maskCommand, .maskShift]))
        XCTAssertFalse(ModifierClickKeys.command.matches([.maskCommand, .maskControl]))
        XCTAssertFalse(ModifierClickKeys.command.matches([.maskCommand, .maskSecondaryFn]))
        XCTAssertFalse(([.option, .shift] as ModifierClickKeys).matches([.maskAlternate, .maskShift, .maskCommand]))
    }

    func testNoModifierNeverMatches() {
        XCTAssertFalse(ModifierClickKeys.command.matches([]))
    }

    func testEmptySetNeverMatches() {
        XCTAssertFalse(ModifierClickKeys().matches([]))
        XCTAssertFalse(ModifierClickKeys().matches(.maskCommand))
    }

    func testIgnoresNonModifierFlags() {
        // Caps Lock and the numeric-pad flag must not prevent a match.
        XCTAssertTrue(ModifierClickKeys.command.matches([.maskCommand, .maskAlphaShift, .maskNumericPad]))
    }

    func testDisplayStringUsesAppleOrder() {
        XCTAssertEqual(ModifierClickKeys([.command, .shift, .option, .control, .function]).displayString, "fn⌃⌥⇧⌘")
        XCTAssertEqual(ModifierClickKeys([.shift, .option]).displayString, "⌥⇧")
        XCTAssertEqual(ModifierClickKeys.command.displayString, "⌘")
        XCTAssertEqual(ModifierClickKeys().displayString, "")
    }

    func testMigratesLegacyTrigger() {
        XCTAssertTrue(ModifierClickKeys.migrated(fromLegacyTrigger: "off") == (false, .command))
        XCTAssertTrue(ModifierClickKeys.migrated(fromLegacyTrigger: "command") == (true, .command))
        XCTAssertTrue(ModifierClickKeys.migrated(fromLegacyTrigger: "option") == (true, .option))
        XCTAssertTrue(ModifierClickKeys.migrated(fromLegacyTrigger: "shift") == (true, .shift))
        XCTAssertTrue(ModifierClickKeys.migrated(fromLegacyTrigger: "unknown") == (true, .command))
    }
}
