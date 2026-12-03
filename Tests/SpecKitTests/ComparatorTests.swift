import Testing
@testable import SpecKit

@Suite struct ComparatorTests {
    @Test func cellsSplitOnTwoOrMoreSpaces() {
        #expect(Comparator.cells("Giulia  companion   path 2") == ["Giulia", "companion", "path 2"])
        #expect(Comparator.cells("Connected to MeshCore-Base") == ["Connected to MeshCore-Base"])
    }

    @Test func spacingBetweenColumnsDoesNotMatter() {
        #expect(Comparator.lineMatches(expected: "Rocca  repeater  path 0", actual: "Rocca      repeater  path 0"))
    }

    @Test func singleSpaceIsPartOfTheCell() {
        #expect(!Comparator.lineMatches(expected: "Rocca  repeater", actual: "Rocca repeater"))
    }

    @Test func wildcardMatchesAnyCell() {
        #expect(Comparator.lineMatches(expected: "key  *", actual: "key  0f9e8d"))
        #expect(!Comparator.lineMatches(expected: "key  *", actual: "key"))
    }

    @Test func fieldWildcardMatchesAnyValueOfThatField() {
        #expect(Comparator.lineMatches(expected: "set_channel  secret=*", actual: "set_channel  secret=0f9e8d"))
        #expect(!Comparator.lineMatches(expected: "set_channel  secret=*", actual: "set_channel  key=0f9e8d"))
        #expect(!Comparator.lineMatches(expected: "set_channel  secret=*", actual: "set_channel  secret="))
    }

        @Test func lineCountMustMatch() {
        #expect(!Comparator.matches(expected: [], actual: ["Disconnected"]))
        #expect(Comparator.matches(expected: [], actual: []))
    }

    @Test func diffMarksMismatches() {
        let diff = Comparator.diff(
            expected: ["Giulia  companion  path 2", "Rocca  repeater  path 0"],
            actual: ["Giulia  companion  path 2", "Rocca  repeater  path 1", "Colle  repeater  path 1"]
        )
        #expect(diff == """
              Giulia  companion  path 2
            - Rocca  repeater  path 0
            + Rocca  repeater  path 1
            + Colle  repeater  path 1
            """)
    }

    @Test func diffOfTwoEmptyProjections() {
        #expect(Comparator.diff(expected: [], actual: []) == "  (empty)")
    }
}
