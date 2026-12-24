import Foundation
import Testing

@testable import AntiAITunesCore

struct DecisionTests {
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func describesADecision() {
        let ai = Decision(name: "the velvet sundown", label: "The Velvet Sundown", isAI: true, decidedAt: date)
        #expect(ai.id == "the velvet sundown")
        #expect(ai.title == "The Velvet Sundown")
        #expect(ai.detail == "AI · \(MenuState.text(date))")
        let allowed = Decision(name: "atomship", label: nil, isAI: false, decidedAt: date)
        #expect(allowed.title == "atomship")
        #expect(allowed.detail == "Not AI · \(MenuState.text(date))")
        #expect(allowed.reportURL == nil)
    }

    @Test func reportsAnAIArtistWithTheNameEncoded() {
        let ai = Decision(name: "a+b & c", label: "A+B & C", isAI: true, decidedAt: date)
        #expect(
            ai.reportURL?.absoluteString
                == "https://github.com/CennoxX/spotify-ai-blocker/issues/new?template=ai-artist.yml&artist_name=A%2BB%20%26%20C"
        )
    }

    @Test func reportsTheSongInTheNotes() {
        let base =
            "https://github.com/CennoxX/spotify-ai-blocker/issues/new?template=ai-artist.yml&artist_name=Example%20Artist"
        var ai = Decision(
            name: "example artist", label: "Example Artist", isAI: true, decidedAt: date, trackName: "A+B & \"C\"",
            trackAlbum: "Example Album")
        #expect(
            ai.reportURL?.absoluteString
                == base
                + "&other_reason=Marked%20as%20AI%20while%20%22A%2BB%20%26%20%22C%22%22%20from%20%22Example%20Album%22%20played%20in%20Apple%20Music."
        )
        ai.trackAlbum = ""
        #expect(
            ai.reportURL?.absoluteString
                == base
                + "&other_reason=Marked%20as%20AI%20while%20%22A%2BB%20%26%20%22C%22%22%20played%20in%20Apple%20Music.")
    }

    @Test func describesAnEmptyList() {
        #expect(Decision.placeholder(for: []) == "Artists you mark as AI or Not AI appear here.")
        #expect(
            Decision.placeholder(for: [Decision(name: "atomship", label: nil, isAI: false, decidedAt: date)]) == nil)
    }
}
