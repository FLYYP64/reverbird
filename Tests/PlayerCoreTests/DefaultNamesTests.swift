import Testing
@testable import PlayerCore

@Test func defaultNamesFollowTheLanguageButTheUsersOwnNamesStay() {
    let english = ["Domyślna": "Default", "Lista %lld": "List %lld", "Najczęściej grane": "Most played"]
    var lib = Library()
    lib.playlists = ["Domyślna", "Lista 3", "Moja", "Lista przebojów"].map { Playlist(name: $0) }
    lib.smart = SmartPlaylist.builtIn
    lib.smart[0].name = "Moja ulubiona"

    lib.translateDefaultNames { english[$0] ?? $0 }
    #expect(lib.playlists.map(\.name) == ["Default", "List 3", "Moja", "Lista przebojów"])
    #expect(lib.smart.map(\.name) == ["Moja ulubiona", "Most played", "Ostatnio dodane", "Nigdy niegrane"])

    lib.translateDefaultNames { $0 }
    #expect(lib.playlists.map(\.name) == ["Domyślna", "Lista 3", "Moja", "Lista przebojów"])
    #expect(lib.smart[1].name == "Najczęściej grane")
}
