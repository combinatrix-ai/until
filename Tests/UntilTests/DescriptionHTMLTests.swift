import XCTest
@testable import Until

final class DescriptionHTMLTests: XCTestCase {
  func testPlainTextKeepsItsLineBreaks() {
    XCTAssertEqual(descriptionHTML("Agenda\n1. Intro\r\n2. Demo"), "Agenda<br>1. Intro<br>2. Demo")
  }

  func testPlainTextIsEscapedBeforeParsingAsHTML() {
    XCTAssertEqual(descriptionHTML("a < b & c\nd"), "a &lt; b &amp; c<br>d")
  }

  func testInlineHTMLWithNewlinesKeepsItsTagsAndBreaks() {
    XCTAssertEqual(descriptionHTML("<b>Agenda</b>\nIntro"), "<b>Agenda</b><br>Intro")
  }

  func testHTMLThatBreaksItsOwnLinesIsLeftAlone() {
    let html = "<ul>\n<li>Intro</li>\n</ul>Notes<br>Doc"
    XCTAssertEqual(descriptionHTML(html), html)
  }
}
