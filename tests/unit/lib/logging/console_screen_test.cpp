////////////////////////////////////////////////////////////////////////
// Crystal Server - an opensource roleplaying game
////////////////////////////////////////////////////////////////////////
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
////////////////////////////////////////////////////////////////////////

#include <boost/ut.hpp>

#include "lib/logging/console_screen.hpp"

using namespace boost::ut;
using namespace console;
using Code = Key::Code;

namespace {
	void typeText(LineEditor &editor, std::u32string_view text) {
		for (const char32_t c : text) {
			editor.press({ Code::Character, c });
		}
	}

	// The test library would print the keys.
	bool sameKeys(const std::vector<Key> &keys, const std::vector<Key> &expected) {
		return std::ranges::equal(keys, expected);
	}
}

suite<"console_screen"> consoleScreenTest = [] {
	test("a command is typed, corrected and sent") = [] {
		LineEditor editor;
		typeText(editor, U"onlne");
		editor.press({ Code::Left });
		editor.press({ Code::Left });
		typeText(editor, U"i");
		expect(editor.text() == U"online");
		editor.press({ Code::Home });
		editor.press({ Code::Delete });
		editor.press({ Code::End });
		editor.press({ Code::Backspace });
		expect(editor.text() == U"nlin");
		const auto line = editor.press({ Code::Enter });
		expect(line.has_value() and *line == U"nlin");
		expect(editor.text().empty());
		expect(not editor.press({ Code::Enter }).has_value());
	};

	test("the up and down keys bring back earlier commands and the draft") = [] {
		LineEditor editor;
		for (const auto* line : { U"save", U"online", U"online" }) {
			typeText(editor, line);
			editor.press({ Code::Enter });
		}
		typeText(editor, U"ki");
		editor.press({ Code::Up });
		expect(editor.text() == U"online");
		editor.press({ Code::Up });
		editor.press({ Code::Up });
		expect(editor.text() == U"save");
		editor.press({ Code::Down });
		editor.press({ Code::Down });
		editor.press({ Code::Down });
		expect(editor.text() == U"ki");
	};

	test("a long command never wraps") = [] {
		LineEditor editor;
		typeText(editor, U"0123456789");
		expect(editor.view(5).text == U"6789" and editor.view(5).cursor == 4_ul);
		editor.press({ Code::Home });
		expect(editor.view(5).text == U"01234" and editor.view(5).cursor == 0_ul);
		expect(render({}, &editor, 8) == "\r\x1b[K> 01234\x1b[5D");
		expect(editor.view(0).text.empty());
	};

	test("a player's text cannot steer the terminal") = [] {
		expect(clean("a\x1b[2Jb\tc\x07") == "a?[2Jb    c?");
		expect(clean("\xC2\x9B"
		             "31m")
		       == "?31m"); // the same sequence as one character
		expect(clean("K\xF6nig") == "K\xC3\xB6nig"); // Latin-1, as the client sends it
		expect(clean("K\xC3\xB6nig") == "K\xC3\xB6nig");
	};

	test("lines keep their order and answers can come first") = [] {
		LineQueue queue(10);
		queue.push("one\r\ntwo\n", Color::Normal, false);
		queue.push("answer", Color::Green, true);
		expect(queue.size() == 3_ul);
		const auto answers = queue.take(10, true);
		expect(answers.size() == 1_ul and answers[0].text == "answer");
		const auto lines = queue.take(1, false);
		expect(lines.size() == 1_ul and lines[0].text == "one");
		expect(queue.take(10, false)[0].text == "two");
	};

	test("the oldest lines go when nobody reads them") = [] {
		LineQueue queue(2);
		for (const auto* line : { "one", "two", "three", "four" }) {
			queue.push(line, Color::Normal, false);
		}
		const auto lines = queue.take(10, false);
		expect(lines.size() == 3_ul);
		expect(lines[0].text == "--- 2 lines were not shown here ---");
		expect(lines[1].text == "three" and lines[2].text == "four");
	};

	test("keys of a Unix terminal") = [] {
		KeyDecoder decoder;
		expect(sameKeys(decoder.decode("a\x1b[A\x1b[3~\r\x7f"), { { Code::Character, U'a' }, { Code::Up }, { Code::Delete }, { Code::Enter }, { Code::Backspace } }));
		expect(decoder.decode("\xC3").empty());
		expect(sameKeys(decoder.decode("\xB6"), { { Code::Character, 0xF6 } }));
		expect(sameKeys(decoder.decode("\x1b"), { { Code::Escape } }));
	};
};
