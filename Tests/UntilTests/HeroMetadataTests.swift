import XCTest
@testable import Until

final class HeroMetadataTests: XCTestCase {
  func testHeroMetadataIncludesLocationAndProvider() {
    let event = makeEvent(
      location: "Boardroom",
      conferenceUrl: "https://zoom.us/j/123456"
    )

    XCTAssertEqual(Array(heroMetadataParts(for: event).dropFirst()), ["Boardroom", "Zoom"])
  }

  func testHeroMetadataDoesNotRepeatProviderFromLocation() {
    let event = makeEvent(
      location: "zoom",
      conferenceUrl: "https://zoom.us/j/123456"
    )

    XCTAssertEqual(Array(heroMetadataParts(for: event).dropFirst()), ["zoom"])
  }

  func testHeroMetadataSkipsWhitespaceOnlyLocation() {
    let event = makeEvent(
      location: " \n ",
      conferenceUrl: "https://zoom.us/j/123456"
    )

    XCTAssertEqual(Array(heroMetadataParts(for: event).dropFirst()), ["Zoom"])
  }

  func testHeroMetadataFallsBackToTimeOnly() {
    let event = makeEvent()

    XCTAssertEqual(heroMetadataParts(for: event).count, 1)
  }

  func testHeroMetadataCountsOtherGuestsButNotYouOrRooms() {
    let event = makeEvent(attendees: [
      Attendee(email: "me@example.test", name: "", responseStatus: "accepted", selfUser: true, resource: false),
      Attendee(email: "a@example.test", name: "A", responseStatus: "accepted", selfUser: false, resource: false),
      Attendee(email: "b@example.test", name: "B", responseStatus: "tentative", selfUser: false, resource: false),
      Attendee(email: "room@example.test", name: "Room", responseStatus: "accepted", selfUser: false, resource: true)
    ])

    XCTAssertEqual(heroMetadataParts(for: event).last, loc("%d guests", 2))
  }

  func testHeroMetadataSaysOneGuestInTheSingular() {
    let event = makeEvent(attendees: [
      Attendee(email: "a@example.test", name: "A", responseStatus: "accepted", selfUser: false, resource: false)
    ])

    XCTAssertEqual(heroMetadataParts(for: event).last, loc("1 guest"))
  }
}
