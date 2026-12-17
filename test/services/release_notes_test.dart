import 'package:flutter_test/flutter_test.dart';
import 'package:saragama/models/release_notes.dart';

void main() {
  test('bold headings with a line under each (the 3.0.1+ format)', () {
    final notes = parseReleaseNotes('''
**Songs play reliably again**
Fixes songs that kept buffering and never started.

**Tell us what went wrong**
Report a song that won't play, right from the error message.
''');
    expect(notes.map((n) => n.title),
        ['Songs play reliably again', 'Tell us what went wrong']);
    expect(notes.first.lines.single.text,
        'Fixes songs that kept buffering and never started.');
  });

  test('the important marker is found and never shown', () {
    const body = '<!-- important -->\n**Please update**\nSongs are fixed.';
    expect(isImportantRelease(body), isTrue);
    expect(parseReleaseNotes(body).single.title, 'Please update');
    expect(isImportantRelease('An important fix'), isFalse);
  });

  test('v3.0.0: emoji headings directly above bullets', () {
    final notes = parseReleaseNotes('''
Gravity Music 3.0 brings a completely redesigned app.

🎨 New design
- Every screen redesigned: a calmer dark theme
- Home: a big "Made for you" mix up top

🎧 Playback
- New Buffer size setting (Android)
''');
    expect(notes.map((n) => n.title), [null, 'New design', 'Playback']);
    expect(notes[1].lines, hasLength(2));
    expect(notes[1].lines.every((l) => l.bullet), isTrue);
  });

  test('v2.x: # headings, inline markdown and nested lists', () {
    final notes = parseReleaseNotes('''
# Gravity Music v2.1.0

## ✨ What's New

### 🎚️ Equalizer

* **Android Equalizer**
  * Uses the `native` system, see [docs](https://example.com)
''');
    expect(notes.single.title, 'Equalizer', reason: 'empty headings dropped');
    expect(notes.single.lines.map((l) => l.text),
        ['Android Equalizer', 'Uses the native system, see docs']);
  });

  test('empty notes are fine', () {
    expect(parseReleaseNotes(''), isEmpty);
    expect(parseReleaseNotes('\r\n---\r\n'), isEmpty);
  });
}
