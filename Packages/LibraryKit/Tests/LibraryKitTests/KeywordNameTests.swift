@testable import LibraryKit
import Testing

/// The separator reserved for a hierarchy of keywords.
struct KeywordNameTests {
    @Test func aNameLosesTheSeparatorAndIsTrimmed() {
        #expect(KeywordName.cleaned("Animals|Birds") == "AnimalsBirds")
        #expect(KeywordName.cleaned(" Tit |") == "Tit")
        #expect(KeywordName.cleaned("Tit") == "Tit")
    }

    @Test func aNameMadeOfTheSeparatorAloneIsNoKeyword() {
        #expect(KeywordName.cleaned("|") == nil)
        #expect(KeywordName.cleaned(" | ") == nil)
    }

    @Test func keywordsAlreadyOnThePhotoAreKeptAsTheyAre() {
        let typed = KeywordName.typed(["From|Photos", "New|One", "|"], keeping: ["From|Photos"])
        #expect(typed == ["From|Photos", "NewOne"])
    }
}
