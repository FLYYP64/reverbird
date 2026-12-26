import Foundation
import Testing
@testable import PlayerCore

@Test func closingTheWindowDoesNotQuitUnlessChosen() throws {
    #expect(Settings().quitOnWindowClose == false)
    // Dawny klucz był domyślnie włączony i siedzi w zapisanych plikach — nie może włączyć opcji.
    let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"quitOnClose":true}"#.utf8))
    #expect(!old.quitOnWindowClose)
    var chosen = Settings()
    chosen.quitOnWindowClose = true
    #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(chosen)).quitOnWindowClose)
}
