import Foundation
import Testing
@testable import IPAInstallerCore

@Test func versionNumericOrder() {
    #expect(Version.compare("1.2", "1.10") == .orderedAscending)
    #expect(Version.compare("200.5", "191.0") == .orderedDescending)
    #expect(Version.compare("6.13.5", "6.13.5") == .orderedSame)
    #expect(Version.compare("1.0", "1.0.0") == .orderedSame)
}

@Test func versionSuffixesAndZeros() {
    #expect(Version.compare("1.0b2", "1.0b1") == .orderedDescending)
    #expect(Version.compare("01.2", "1.2") == .orderedSame)
    #expect(Version.compare("3.36", "3.100") == .orderedAscending)
}
